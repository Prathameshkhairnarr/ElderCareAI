"""Role retirement and elder-scoped care must not access another account."""
import pytest
from fastapi import HTTPException
from pydantic import ValidationError
from sqlalchemy import create_engine
from sqlalchemy.orm import Session
from database.engine import Base
from database.models import User, Guardian, HealthProfile, HealthVital
from schemas.schemas import RegisterRequest
from routers.guardian import get_elder_care, linked_elder
from services.auth_service import get_current_user, create_access_token
from routers.auth import refresh_token


@pytest.fixture
def db():
    engine = create_engine('sqlite:///:memory:')
    Base.metadata.create_all(engine)
    with Session(engine) as session:
        users = [User(id=i, name=role, phone=f'+91900000000{i}', password_hash='unused', role=role, is_active=True)
                 for i, role in [(1, 'guardian'), (2, 'elder'), (3, 'elder'), (4, 'child')]]
        session.add_all(users)
        session.add(Guardian(user_id=2, name='guardian', phone='9000000001', is_primary=True))
        session.add(HealthProfile(user_id=2, blood_group='B+'))
        session.add(HealthProfile(user_id=3, blood_group='A+'))
        session.add(HealthVital(user_id=2, type='heart_rate', value=72, unit='bpm'))
        session.commit()
        yield session
    engine.dispose()


def test_child_registration_rejected():
    with pytest.raises(ValidationError):
        RegisterRequest(name='Retired', phone='9000000004', password='1234', role='child')
    for role in ('elder', 'guardian'):
        assert RegisterRequest(name='User', phone='9000000001', password='1234', role=role).role == role


def test_care_subject_and_access(db):
    guardian = db.get(User, 1)
    assert get_elder_care(2, guardian, db)['profile']['blood_group'] == 'B+'
    assert get_elder_care(2, guardian, db)['summary']['heart_rate']['value'] == 72
    for subject, caller in [(3, guardian), (4, guardian), (2, db.get(User, 2))]:
        with pytest.raises(HTTPException) as error:
            linked_elder(subject, caller, db)
        assert error.value.status_code == 403


def test_retired_session_and_refresh_rejected(db):
    token = create_access_token({'sub': '4', 'role': 'child'})
    with pytest.raises(HTTPException) as error:
        get_current_user(token, db)
    assert error.value.status_code == 403
    with pytest.raises(HTTPException) as error:
        refresh_token('Bearer ' + token, db)
    assert error.value.status_code == 403
