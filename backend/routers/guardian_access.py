from datetime import datetime, timezone
from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session
from database.engine import get_db
from database.models import User, Guardian, GuardianAccess, Task, Alert, HealthVital
from services.auth_service import get_current_user
from utils.phone_utils import phone_matches, normalize_phone
from schemas.guardian_schemas import LinkElderRequest

router = APIRouter()


def view(row, db):
    elder = db.get(User, row.elder_id)
    guardian = db.get(User, row.guardian_id)
    return dict(id=row.id, elder_id=row.elder_id, guardian_id=row.guardian_id,
                elder_name=elder.name, guardian_name=guardian.name,
                guardian_phone=guardian.phone, status=row.status,
                nickname=row.nickname, veda_approved=row.veda_approved,
                veda_enabled=row.veda_enabled)


@router.get("/care/connections")
def connections(user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    column = GuardianAccess.guardian_id if user.role == "guardian" else GuardianAccess.elder_id
    return [view(row, db) for row in db.query(GuardianAccess).filter(column == user.id).all()]


@router.post("/care/requests")
def request_access(body: LinkElderRequest, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    if user.role != "guardian":
        raise HTTPException(403, "Guardian account required")
    elder = db.query(User).filter(phone_matches(User.phone, body.elder_phone), User.role == "elder", User.is_active == True).first()
    if not elder:
        raise HTTPException(404, "No registered elder found")
    # Serialize requests and approvals for this elder, including the guardian limit.
    db.query(User).filter(User.id == elder.id).with_for_update().first()
    row = db.query(GuardianAccess).filter_by(elder_id=elder.id, guardian_id=user.id).first()
    if row is None:
        row = GuardianAccess(elder_id=elder.id, guardian_id=user.id)
        db.add(row)
    elif row.status != "approved" or db.query(Guardian).filter(
        Guardian.user_id == elder.id, phone_matches(Guardian.phone, user.phone)
    ).first() is None:
        row.status = "pending"
        row.veda_approved = False
        row.veda_enabled = False
    db.commit()
    return view(row, db)


class Decision(BaseModel):
    accept: bool
    allow_veda: bool = False


@router.post("/care/requests/{request_id}/decision")
def decide(request_id: int, body: Decision, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    if user.role != "elder":
        raise HTTPException(403, "Elder approval required")
    db.query(User).filter(User.id == user.id).with_for_update().first()
    row = db.query(GuardianAccess).filter_by(id=request_id, elder_id=user.id).first()
    if not row:
        raise HTTPException(404, "Request not found")
    guardian = db.get(User, row.guardian_id)
    link = db.query(Guardian).filter(Guardian.user_id == user.id, phone_matches(Guardian.phone, guardian.phone)).first()
    if body.accept:
        if link is None:
            count = db.query(Guardian).filter_by(user_id=user.id).count()
            if count >= 5:
                raise HTTPException(409, "Maximum five guardians allowed")
            db.add(Guardian(user_id=user.id, name=guardian.name, phone=normalize_phone(guardian.phone), is_primary=count == 0))
        row.status = "approved"
        row.veda_approved = body.allow_veda
        if not body.allow_veda:
            row.veda_enabled = False
    else:
        if link:
            db.delete(link)
        row.status = "revoked" if row.status == "approved" else "declined"
        row.veda_approved = False
        row.veda_enabled = False
    db.commit()
    return view(row, db)


class Preferences(BaseModel):
    nickname: str = Field(default="", max_length=60)
    veda_enabled: bool = False


@router.patch("/care/connections/{elder_id}")
def preferences(elder_id: int, body: Preferences, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    from routers.guardian import linked_elder
    linked_elder(elder_id, user, db)
    row = db.query(GuardianAccess).filter_by(elder_id=elder_id, guardian_id=user.id).first()
    if row is None:
        row = GuardianAccess(elder_id=elder_id, guardian_id=user.id, status="approved", veda_approved=False)
        db.add(row)
    if body.veda_enabled and not row.veda_approved:
        raise HTTPException(403, "The elder must approve Veda access in their profile")
    row.nickname = body.nickname.strip()
    row.veda_enabled = body.veda_enabled
    db.commit()
    return view(row, db)


@router.get("/care/veda/{elder_id}")
def briefing(elder_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    from routers.guardian import linked_elder
    elder = linked_elder(elder_id, user, db)
    row = db.query(GuardianAccess).filter_by(elder_id=elder_id, guardian_id=user.id, status="approved").first()
    if not row or not row.veda_approved or not row.veda_enabled:
        raise HTTPException(403, "Enable Veda after the elder approves access")
    tasks = db.query(Task).filter_by(elder_id=elder_id).all()
    now = datetime.now(timezone.utc)
    today = [t for t in tasks if (t.scheduled_time or t.created_at).date() == now.date()]
    pending = [t.title for t in tasks if t.status in ("pending", "snoozed", "missed")]
    done = sum(t.status == "done" for t in today)
    alerts = db.query(Alert).filter_by(user_id=elder_id, is_read=False).all()
    emergencies = [a for a in alerts if "sos" in a.alert_type.lower() or "emergency" in a.alert_type.lower()]
    name = row.nickname or elder.name
    summary = f"{name} has completed {done} of {len(today)} tasks scheduled today."
    if emergencies:
        summary += f" There are {len(emergencies)} unread emergency alerts. Please review SOS."
    if pending:
        summary += " Pending tasks include " + ", ".join(pending[:5]) + "."
    vital = db.query(HealthVital).filter_by(user_id=elder_id).order_by(HealthVital.recorded_at.desc()).first()
    if vital:
        summary += f" The latest saved {vital.type.replace('_', ' ')} reading is {vital.value} {vital.unit}, recorded on {vital.recorded_at.strftime('%d %B at %H:%M')} UTC."
    summary += " This update reflects saved records; it does not confirm their current physical condition."
    return dict(summary=summary, name=name, generated_at=now.isoformat(),
                pending=pending, completed=done, total=len(today), emergency_count=len(emergencies))
