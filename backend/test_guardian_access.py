import unittest
from fastapi import HTTPException
from sqlalchemy import create_engine
from sqlalchemy.orm import Session
from database.engine import Base
from database.models import User, Guardian, GuardianAccess
from routers.guardian_access import request_access, decide, preferences, briefing, Decision, Preferences
from schemas.guardian_schemas import LinkElderRequest


class GuardianAccessTests(unittest.TestCase):
    def test_access_requires_elder_approval_and_revocation_is_immediate(self):
        engine = create_engine("sqlite://")
        Base.metadata.create_all(engine)
        with Session(engine) as db:
            guardian = User(id=1, name="Guardian", phone="9000000001", password_hash="test", role="guardian", is_active=True)
            elder = User(id=2, name="Elder", phone="9000000002", password_hash="test", role="elder", is_active=True)
            stranger = User(id=3, name="Other", phone="9000000003", password_hash="test", role="elder", is_active=True)
            db.add_all([guardian, elder, stranger])
            db.commit()
            request = request_access(LinkElderRequest(elder_phone=elder.phone), guardian, db)
            assert request["status"] == "pending"
            assert db.query(Guardian).count() == 0
            assert request_access(LinkElderRequest(elder_phone=elder.phone), guardian, db)["id"] == request["id"]
            with self.assertRaises(HTTPException):
                decide(request["id"], Decision(accept=True), stranger, db)
            with self.assertRaises(HTTPException):
                briefing(elder.id, guardian, db)
            decide(request["id"], Decision(accept=True, allow_veda=False), elder, db)
            with self.assertRaises(HTTPException):
                preferences(elder.id, Preferences(nickname="Mum", veda_enabled=True), guardian, db)
            decide(request["id"], Decision(accept=True, allow_veda=True), elder, db)
            saved = preferences(elder.id, Preferences(nickname="Mum", veda_enabled=True), guardian, db)
            assert saved["nickname"] == "Mum"
            assert briefing(elder.id, guardian, db)["name"] == "Mum"
            assert db.query(Guardian).count() == 1
            decide(request["id"], Decision(accept=False), elder, db)
            assert db.query(Guardian).count() == 0
            with self.assertRaises(HTTPException):
                briefing(elder.id, guardian, db)
            assert db.query(GuardianAccess).one().veda_enabled is False
    