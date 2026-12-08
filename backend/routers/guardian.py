"""
Guardian management and dashboard.
"""
from typing import List, Optional
from fastapi import APIRouter, Depends, HTTPException, status, Query
from sqlalchemy.orm import Session
from sqlalchemy import func

from database.engine import get_db
from database.models import User, Guardian, Alert, SosLog, RiskState
from schemas import guardian_schemas, schemas
from services.auth_service import get_current_user
from services.risk_service import get_current_risk
from utils.phone_utils import normalize_phone, phone_matches

router = APIRouter(tags=["Guardian"])


@router.get("/guardian/alerts")
def get_all_guardian_alerts(current_user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    if current_user.role != "guardian":
        raise HTTPException(status_code=403, detail="Guardian account required")
    elder_ids = db.query(Guardian.user_id).filter(phone_matches(Guardian.phone, current_user.phone))
    rows = db.query(Alert, User.name).join(User, User.id == Alert.user_id).filter(
        Alert.user_id.in_(elder_ids), User.role == "elder"
    ).order_by(Alert.created_at.desc()).all()
    return [dict(schemas.AlertOut.model_validate(a).model_dump(mode="json"), elder_id=a.user_id,
                 elder_name=name) for a, name in rows]


@router.patch("/guardian/elder/{elder_id}/alerts/{alert_id}/read")
def read_elder_alert(elder_id: int, alert_id: int, current_user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    linked_elder(elder_id, current_user, db)
    alert = db.query(Alert).filter(Alert.id == alert_id, Alert.user_id == elder_id).first()
    if alert is None:
        raise HTTPException(status_code=404, detail="Alert not found")
    alert.is_read = True
    db.commit()
    return {"ok": True}


@router.delete("/guardian/elder/{elder_id}/link", status_code=204)
def unlink_elder(elder_id: int, current_user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    linked_elder(elder_id, current_user, db)
    db.query(Guardian).filter(Guardian.user_id == elder_id, phone_matches(Guardian.phone, current_user.phone)).delete(synchronize_session=False)
    db.commit()


def linked_elder(elder_id: int, current_user: User, db: Session) -> User:
    """Resolve the subject before any guardian read or mutation."""
    if current_user.role != "guardian":
        raise HTTPException(status_code=403, detail="Guardian account required")
    link = db.query(Guardian).filter(
        Guardian.user_id == elder_id,
        phone_matches(Guardian.phone, current_user.phone),
    ).first()
    elder = db.query(User).filter(User.id == elder_id, User.role == "elder").first()
    if link is None or elder is None:
        raise HTTPException(status_code=403, detail="Elder is not in your care circle")
    return elder


@router.get("/guardian/elder/{elder_id}/care")
def get_elder_care(elder_id: int, current_user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    from routers.health import get_health_profile, get_health_summary
    from routers.medication import get_user_medications, get_prescriptions
    from schemas.medication_schemas import UserMedicationResponse, PrescriptionResponse
    from schemas.health_schemas import VitalResponse
    elder = linked_elder(elder_id, current_user, db)
    summary = get_health_summary(current_user=elder, db=db)
    return {
        "guardians": [guardian_schemas.GuardianResponse.model_validate(g).model_dump(mode="json") for g in db.query(Guardian).filter(Guardian.user_id == elder_id).all()],
        "profile": get_health_profile(current_user=elder, db=db).model_dump(mode="json"),
        "summary": {name: VitalResponse.model_validate(value).model_dump(mode="json") if value is not None else None
                    for name in type(summary).model_fields for value in [getattr(summary, name)]},
        "medications": [UserMedicationResponse.model_validate(m).model_dump(mode="json") for m in get_user_medications(current_user=elder, db=db)],
        "prescriptions": [PrescriptionResponse.model_validate(p).model_dump(mode="json") for p in get_prescriptions(current_user=elder, db=db)],
    }


from schemas.medication_schemas import UserMedicationCreate, UserMedicationResponse
from schemas.health_schemas import HealthProfileCreate, HealthProfileResponse


@router.post("/guardian/elder/{elder_id}/medications", response_model=UserMedicationResponse)
def add_elder_medication(elder_id: int, body: UserMedicationCreate, current_user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    from routers.medication import add_user_medication
    elder = linked_elder(elder_id, current_user, db)
    return add_user_medication(medication=body, current_user=elder, db=db)


@router.delete("/guardian/elder/{elder_id}/medications/{med_id}", status_code=204)
def remove_elder_medication(elder_id: int, med_id: int, current_user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    from routers.medication import delete_user_medication
    elder = linked_elder(elder_id, current_user, db)
    return delete_user_medication(med_id=med_id, current_user=elder, db=db)


@router.post("/guardian/elder/{elder_id}/profile", response_model=HealthProfileResponse)
def update_elder_profile(elder_id: int, body: HealthProfileCreate, current_user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    from routers.health import upsert_health_profile
    elder = linked_elder(elder_id, current_user, db)
    return upsert_health_profile(body=body, current_user=elder, db=db)


@router.post("/guardians", response_model=guardian_schemas.GuardianResponse, status_code=status.HTTP_201_CREATED)
def add_guardian(
    guardian: guardian_schemas.GuardianCreate,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """Add a guardian for the current user (Elder)."""
    # Check if already exists by phone for this user
    normalized_phone = normalize_phone(guardian.phone)
    existing = (
        db.query(Guardian)
        .filter(Guardian.user_id == current_user.id, phone_matches(Guardian.phone, normalized_phone))
        .first()
    )
    if existing:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Guardian with this phone number already added.",
        )

    # Check limit? (Optional, maybe max 5)
    count = db.query(Guardian).filter(Guardian.user_id == current_user.id).count()
    if count >= 5:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Maximum 5 guardians allowed.",
        )

    new_guardian = Guardian(
        user_id=current_user.id,
        name=guardian.name,
        phone=normalized_phone,
        email=guardian.email,
        is_primary=guardian.is_primary,
    )
    
    # If this is primary, unset others
    if guardian.is_primary:
        db.query(Guardian).filter(Guardian.user_id == current_user.id).update({Guardian.is_primary: False})

    db.add(new_guardian)
    db.commit()
    db.refresh(new_guardian)
    return new_guardian

@router.post("/guardian/link", response_model=guardian_schemas.GuardianResponse, status_code=status.HTTP_201_CREATED)
def link_elder(
    req: guardian_schemas.LinkElderRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """Link an existing Elder profile to the current Guardian."""
    if current_user.role != "guardian":
        raise HTTPException(status_code=403, detail="Guardian account required")
    normalized_elder_phone = normalize_phone(req.elder_phone)
    elder = db.query(User).filter(phone_matches(User.phone, normalized_elder_phone), User.role == "elder", User.is_active == True).first()
    
    if not elder or elder.role != "elder":
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="User with this phone number not found. They must install the app first."
        )
    
    normalized_guardian_phone = normalize_phone(current_user.phone)
    existing = (
        db.query(Guardian)
        .filter(Guardian.user_id == elder.id, phone_matches(Guardian.phone, normalized_guardian_phone))
        .first()
    )
    
    if existing:
        return existing

    count = db.query(Guardian).filter(Guardian.user_id == elder.id).count()
    if count >= 5:
        raise HTTPException(status_code=400, detail="This elder already has five guardians.")
        
    new_guardian = Guardian(
        user_id=elder.id,
        name=current_user.name,
        phone=normalized_guardian_phone,
        email=getattr(current_user, "email", None),
        is_primary=count == 0
    )
    
    db.add(new_guardian)
    db.commit()
    db.refresh(new_guardian)
    return new_guardian



@router.get("/guardians", response_model=List[guardian_schemas.GuardianResponse])
def get_guardians(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """List guardians for the current user."""
    return db.query(Guardian).filter(Guardian.user_id == current_user.id).all()


@router.delete("/guardians/{guardian_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_guardian(
    guardian_id: int,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """Remove a guardian."""
    guardian = (
        db.query(Guardian)
        .filter(Guardian.id == guardian_id, Guardian.user_id == current_user.id)
        .first()
    )
    if not guardian:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Guardian not found.",
        )

    db.delete(guardian)
    db.commit()
    return None


@router.get("/guardian/dashboard", response_model=guardian_schemas.GuardianDashboardResponse)
def get_guardian_dashboard(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """
    Get dashboard stats for a Guardian user.
    Shows status of all Elders who have added this user (by phone) as a guardian.
    """
    # 1. Find all Guardian entries where phone matches current_user.phone
    # Note: Phone numbers are normalized for robust matching.
    normalized_phone = normalize_phone(current_user.phone)
    if current_user.role != "guardian":
        raise HTTPException(status_code=403, detail="Guardian account required")
    guardian_entries = db.query(Guardian).filter(phone_matches(Guardian.phone, normalized_phone)).all()

    elders_stats = []
    seen = set()

    for entry in guardian_entries:
        elder = entry.user # The User object (Elder) via relationship
        if not elder or elder.role != "elder" or elder.id in seen:
            continue
        seen.add(elder.id)

        # Get Risk Score — through the same accessor the elder's own /risk
        # endpoint uses.
        #
        # This used to read `elder.risk_state.current_score` straight off the
        # column, which bypasses _apply_decay(). RiskState.current_score is
        # only ever written when a threat is recorded, and decay happens at
        # read time, so the guardian dashboard showed a score that had never
        # decayed: an elder who got one scam SMS weeks ago still looked
        # actively at risk, and the number disagreed with what the elder saw
        # in their own app.
        #
        # The client tried to compensate by POSTing its locally decayed score
        # to /risk/sync — an endpoint that does not exist, so every one of
        # those calls 404'd and the workaround never did anything.
        risk_score = get_current_risk(elder.id, db)["score"]


        # Get Last SOS
        last_sos_log = (
            db.query(SosLog)
            .filter(SosLog.user_id == elder.id)
            .order_by(SosLog.created_at.desc())
            .first()
        )
        last_sos_at = last_sos_log.created_at if last_sos_log else None

        # Get Unread Alerts Count
        unread_count = (
            db.query(Alert)
            .filter(Alert.user_id == elder.id, Alert.is_read == False)
            .count()
        )

        # Get Recent Alerts (last 3)
        recent_alerts = (
            db.query(Alert)
            .filter(Alert.user_id == elder.id)
            .order_by(Alert.created_at.desc())
            .limit(3)
            .all()
        )

        elders_stats.append(
            guardian_schemas.ElderStats(
                elder_id=elder.id,
                elder_name=elder.name,
                elder_phone=elder.phone,
                elder_photo=elder.profile_photo,
                risk_score=risk_score,
                last_sos_at=last_sos_at,
                unread_alerts_count=unread_count,
                recent_alerts=[schemas.AlertOut.model_validate(a) for a in recent_alerts],
            )
        )

    return guardian_schemas.GuardianDashboardResponse(elders=elders_stats)


@router.get("/guardian/elder/{elder_id}/alerts", response_model=List[schemas.AlertOut])
def get_elder_alerts(
    elder_id: int,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """
    Get full alert history for a specific Elder.
    Security: Verifies that current_user is a Guardian for this Elder.
    """
    # 1. Verify Guardian Relationship
    normalized_phone = normalize_phone(current_user.phone)
    guardian_entry = (
        db.query(Guardian)
        .filter(Guardian.user_id == elder_id, phone_matches(Guardian.phone, normalized_phone))
        .first()
    )
    
    if not guardian_entry:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="You are not a guardian for this elder.",
        )

    # 2. Fetch Alerts
    alerts = (
        db.query(Alert)
        .filter(Alert.user_id == elder_id)
        .order_by(Alert.created_at.desc())
        .all()
    )
    
    return [schemas.AlertOut.model_validate(a) for a in alerts]

@router.get("/guardian/elder/{elder_id}/scam_logs", response_model=List[guardian_schemas.ScamLogOut])
def get_elder_scam_logs(
    elder_id: int,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """
    Get identified scam calls and SMS for a specific Elder.
    """
    normalized_phone = normalize_phone(current_user.phone)
    guardian_entry = (
        db.query(Guardian)
        .filter(Guardian.user_id == elder_id, phone_matches(Guardian.phone, normalized_phone))
        .first()
    )
    
    if not guardian_entry:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="You are not a guardian for this elder.",
        )

    from database.models import SmsAnalysis, CallAnalysis

    sms_logs = db.query(SmsAnalysis).filter(SmsAnalysis.user_id == elder_id).order_by(SmsAnalysis.created_at.desc()).limit(20).all()
    call_logs = db.query(CallAnalysis).filter(CallAnalysis.user_id == elder_id).order_by(CallAnalysis.created_at.desc()).limit(20).all()

    logs = []
    for s in sms_logs:
        logs.append(guardian_schemas.ScamLogOut(id=s.id, type="sms", content=s.message, is_scam=s.is_scam, confidence=s.confidence, category=s.category or "Unknown", explanation=s.explanation or "", created_at=s.created_at))
    for c in call_logs:
        logs.append(guardian_schemas.ScamLogOut(id=c.id, type="call", content=c.transcript or "Call Recording", is_scam=c.is_scam, confidence=c.confidence, category=c.category or "Unknown", explanation=c.explanation or "", created_at=c.created_at))
    
    logs.sort(key=lambda x: x.created_at, reverse=True)
    return logs
