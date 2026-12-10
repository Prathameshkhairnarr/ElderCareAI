from datetime import datetime, timezone, timedelta
import pytest
from fastapi import HTTPException
from pydantic import ValidationError
from sqlalchemy import create_engine
from sqlalchemy.orm import Session
from database.engine import Base
from database.models import User, Guardian, Alert, Task, Medicine
from routers.guardian import (link_elder, linked_elder, get_guardian_dashboard,
    get_all_guardian_alerts, read_elder_alert, unlink_elder, get_elder_care,
    add_elder_medication, remove_elder_medication)
from routers.tasks import create_task, update_task_status, get_pending_reminders, delete_task
from schemas.guardian_schemas import LinkElderRequest
from schemas.task_schemas import TaskCreate, TaskUpdate
from schemas.medication_schemas import UserMedicationCreate


@pytest.fixture
def db():
    engine = create_engine('sqlite:///:memory:')
    Base.metadata.create_all(engine)
    with Session(engine) as session:
        session.add_all([
            User(id=1, name='Guardian', phone='+91 90000-00001', password_hash='unused', role='guardian', is_active=True),
            User(id=2, name='Elder', phone='+91 90000-00002', password_hash='unused', role='elder', is_active=True),
            User(id=3, name='Other', phone='9000000003', password_hash='unused', role='guardian', is_active=True),
            User(id=4, name='Unlinked elder', phone='9000000004', password_hash='unused', role='elder', is_active=True),
        ])
        session.commit()
        yield session
    engine.dispose()


def connect(db):
    from routers.guardian_access import decide, Decision
    request = link_elder(LinkElderRequest(elder_phone='+91 90000 00002'), db.get(User, 1), db)
    decide(request["id"], Decision(accept=True), db.get(User, 2), db)
    return db.query(Guardian).filter_by(user_id=2).one()


def test_phone_link_is_idempotent_and_visible(db):
    first = connect(db)
    assert first.is_primary
    assert connect(db).id == first.id
    assert db.query(Guardian).count() == 1
    assert get_guardian_dashboard(db.get(User, 1), db).elders[0].elder_id == 2
    assert linked_elder(2, db.get(User, 1), db).id == 2
    assert get_elder_care(2, db.get(User, 1), db)['profile']['user_id'] == 2
    for phone in ('123', 'abc123456789012345', ''):
        with pytest.raises(ValidationError):
            LinkElderRequest(elder_phone=phone)
    with pytest.raises(HTTPException):
        link_elder(LinkElderRequest(elder_phone='9000000003'), db.get(User, 1), db)


def test_all_alerts_read_and_unlink_scope(db):
    connect(db)
    for i in range(5):
        db.add(Alert(user_id=2, alert_type='scam', title=f'Alert {i}', details='Test', severity='high'))
    db.add(Alert(user_id=4, alert_type='sos', title='Private', severity='high'))
    db.commit()
    guardian = db.get(User, 1)
    alerts = get_all_guardian_alerts(guardian, db)
    assert len(alerts) == 5
    assert all(a['elder_id'] == 2 for a in alerts)
    read_elder_alert(2, alerts[0]['id'], guardian, db)
    assert get_guardian_dashboard(guardian, db).elders[0].unread_alerts_count == 4
    with pytest.raises(HTTPException):
        read_elder_alert(4, alerts[0]['id'], guardian, db)
    unlink_elder(2, guardian, db)
    assert get_all_guardian_alerts(guardian, db) == []
    with pytest.raises(HTTPException):
        get_elder_care(2, guardian, db)


def test_tasks_immediate_snooze_daily_and_access(db):
    connect(db)
    guardian, elder, other = [db.get(User, i) for i in (1, 2, 3)]
    task = create_task(TaskCreate(elder_id=2, title='Drink water', recurrence='daily'), guardian, db)
    assert task.scheduled_time is not None
    assert len(get_pending_reminders(2, elder, db)) == 1
    with pytest.raises(HTTPException):
        update_task_status(task.id, TaskUpdate(status='done'), other, db)
    update_task_status(task.id, TaskUpdate(status='snoozed', snooze_minutes=30), guardian, db)
    assert get_pending_reminders(2, elder, db) == []
    update_task_status(task.id, TaskUpdate(status='done'), elder, db)
    update_task_status(task.id, TaskUpdate(status='done'), elder, db)
    assert db.query(Task).count() == 2
    next_task = db.query(Task).filter(Task.status == 'pending').one()
    assert next_task.scheduled_time > datetime.now(timezone.utc).replace(tzinfo=None)
    delete_task(next_task.id, guardian, db)
    assert db.query(Task).count() == 1
    with pytest.raises(HTTPException):
        create_task(TaskCreate(elder_id=4, title='Not allowed'), guardian, db)


def test_medications_use_linked_elder(db):
    connect(db)
    db.add(Medicine(id=1, name='Test medicine'))
    db.commit()
    guardian = db.get(User, 1)
    med = add_elder_medication(2, UserMedicationCreate(medicine_id=1, dosage_value=1, dosage_unit='tablet', frequency_per_day=1, time_of_day='morning'), guardian, db)
    assert med.user_id == 2
    assert med.dosage_value == 1 and med.time_of_day == 'morning'
    assert len(get_elder_care(2, guardian, db)['medications']) == 1
    remove_elder_medication(2, med.id, guardian, db)
    assert get_elder_care(2, guardian, db)['medications'] == []

def test_shake_sos_reaches_only_approved_guardian_and_deduplicates(db):
    from routers.sos import trigger_sos
    from schemas.schemas import SosRequest
    connect(db)
    elder, guardian, other = [db.get(User, i) for i in (2, 1, 3)]
    body = SosRequest(message='SOS triggered by repeated vigorous phone shaking. Motion alert, not a diagnosis.', idempotency_key='isolated-shake-test')
    first = trigger_sos(body, elder, db)
    second = trigger_sos(body, elder, db)
    assert first.id == second.id
    alerts = [a for a in get_all_guardian_alerts(guardian, db) if a['alert_type'] == 'sos']
    assert len(alerts) == 1
    assert 'shaking' in alerts[0]['details']
    assert get_all_guardian_alerts(other, db) == []
    read_elder_alert(2, alerts[0]['id'], guardian, db)
    assert [a for a in get_all_guardian_alerts(guardian, db) if a['alert_type'] == 'sos'][0]['is_read']
