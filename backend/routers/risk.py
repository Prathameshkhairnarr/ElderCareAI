"""
Risk score endpoints. (Production Hardened)

Changes:
- Wrapped handle_sms_event in try/except with db.rollback()
- Structured logging
"""
import logging
from datetime import datetime, timezone
from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.orm import Session

from database.engine import get_db
from database.models import User, ProcessedMessage, RiskState, SmsAnalysis, RiskEntry
from schemas.schemas import RiskResponse, SmsRiskEvent
from services.auth_service import get_current_user
from services.risk_service import get_current_risk, resolve_risk

logger = logging.getLogger("eldercare")
router = APIRouter(tags=["Risk Score"])


@router.get("/risk", response_model=RiskResponse)
def get_risk_score(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """Return the current user's dynamic risk score (0-100)."""
    result = get_current_risk(current_user.id, db)
    return RiskResponse(**result)


@router.get("/elder/risk-score", response_model=RiskResponse)
def get_elder_risk_score(
    elder_id: int,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """
    Guardian-accessible endpoint to fetch an elder's risk score.
    Also works for the elder themselves.
    """
    # Allow if: user IS the elder, OR user is a guardian
    if current_user.id != elder_id and current_user.role not in ("guardian", "admin"):
        raise HTTPException(status_code=403, detail="Not authorized")

    # Verify elder exists
    elder = db.query(User).filter(User.id == elder_id).first()
    if not elder:
        raise HTTPException(status_code=404, detail="Elder not found")

    result = get_current_risk(elder_id, db)
    return RiskResponse(**result)


@router.post("/risk/resolve/{entry_id}")
def resolve_risk_endpoint(
    entry_id: int,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """Mark a specific risk entry as resolved (e.g. user handled the scam)."""
    try:
        resolve_risk(db, current_user.id, entry_id)
        return {"status": "resolved", "id": entry_id}
    except Exception as e:
        db.rollback()
        logger.error(f"resolve_risk error for user {current_user.id}, entry {entry_id}: {e}")
        raise HTTPException(status_code=500, detail="Failed to resolve risk entry")


@router.post("/risk/sms-event")
def handle_sms_event(
    event: SmsRiskEvent,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """
    Real-time SMS risk event handler.

    Idempotency is PER USER. It used to be global: the lookup had no
    user_id filter and ProcessedMessage.msg_hash carried a global UNIQUE
    constraint, so the first user in the entire system to receive a given
    scam text consumed its hash and every other user got
    {"status": "ignored", "reason": "duplicate"} — no stored analysis, no
    alert, no risk update. Scam campaigns are mass-blasted with identical
    text, which is precisely the case that produced zero protection for
    everyone but the first recipient.
    """
    try:
        # 1. Per-user idempotency
        existing = (
            db.query(ProcessedMessage)
            .filter(
                ProcessedMessage.user_id == current_user.id,
                ProcessedMessage.msg_hash == event.message_hash,
            )
            .first()
        )
        if existing:
            logger.info(
                "SMS event duplicate suppressed for user %s", current_user.id
            )
            return {"status": "ignored", "reason": "duplicate"}

        # 2. Store message metadata
        db.add(
            ProcessedMessage(
                user_id=current_user.id,
                msg_hash=event.message_hash,
                label=event.label,
            )
        )

        # 3. Trust the on-device engine's own category and confidence.
        #
        # The client runs the full analysis; re-deriving a flat 80/90 from
        # the coarse label here used to throw that away and report every
        # detection to the guardian as the same confidence.
        is_fraud = (event.action in ("warn", "block")) if event.action else (
            event.label != "SAFE"
        )
        confidence = event.confidence if event.confidence is not None else (
            0 if event.label == "SAFE" else 75
        )
        category = event.category or (
            "safe" if event.label == "SAFE" else "unknown"
        )
        explanation = event.explanation or (
            "Message appears safe." if not is_fraud
            else f"Fraud detected in message from {event.sender}."
        )
        if event.mechanisms:
            explanation = f"{explanation} | mechanisms: {', '.join(event.mechanisms)}"

        sms_record = SmsAnalysis(
            user_id=current_user.id,
            message=event.content,
            content_hash=event.message_hash,
            is_scam=is_fraud,
            confidence=confidence,
            category=category,
            explanation=explanation,
        )
        db.add(sms_record)

        # 4. Risk entry, so the message is resolvable and shows up linked
        #    in /sms/sms-history and the false-positive flow. The old code
        #    only touched RiskState, leaving every background detection
        #    with risk_entry_id=null and unresolvable.
        if is_fraud:
            existing_entry = (
                db.query(RiskEntry)
                .filter(
                    RiskEntry.user_id == current_user.id,
                    RiskEntry.source_id == event.message_hash,
                )
                .first()
            )
            if not existing_entry:
                db.add(
                    RiskEntry(
                        user_id=current_user.id,
                        source_type="sms",
                        source_id=event.message_hash,
                        risk_score_contribution=max(1, confidence // 5),
                        status="ACTIVE",
                    )
                )

        # 5. Apply risk formula
        profile = db.query(RiskState).filter_by(user_id=current_user.id).first()
        if not profile:
            profile = RiskState(user_id=current_user.id, current_score=0)
            db.add(profile)
            db.flush()

        if not is_fraud:
            impact = -1
        else:
            # Scale with the engine's confidence instead of the label.
            impact = max(5, min(30, confidence // 3))

        # Check multiplier (if last scam was less than 2 hours ago)
        multiplier = 1.0
        now = datetime.now(timezone.utc)
        if profile.last_scam_at:
            last_scam = profile.last_scam_at
            if last_scam.tzinfo is None:
                last_scam = last_scam.replace(tzinfo=timezone.utc)
            if (now - last_scam).total_seconds() < 7200:
                multiplier = 1.5

        if impact > 0:
            profile.last_scam_at = now

        # Update Score — always bounded 0–100
        raw_new_score = profile.current_score + (impact * multiplier)
        profile.current_score = max(0, min(100, int(raw_new_score)))

        db.commit()
        logger.info(
            "SMS risk event for user %s: category=%s action=%s conf=%s new_score=%s",
            current_user.id, category, event.action, confidence,
            profile.current_score,
        )
        return {
            "status": "success",
            "new_score": profile.current_score,
            "category": category,
            "is_fraud": is_fraud,
        }

    except HTTPException:
        raise
    except Exception as e:
        db.rollback()
        logger.error(f"handle_sms_event error for user {current_user.id}: {e}")
        raise HTTPException(status_code=500, detail="Failed to process SMS risk event")
