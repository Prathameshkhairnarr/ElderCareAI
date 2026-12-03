"""
Regression test: SMS idempotency must be per-user.

Scam campaigns blast identical text to thousands of numbers. The old
schema had a global UNIQUE on processed_messages.msg_hash and the endpoint
looked the hash up without a user filter, so the first recipient in the
whole system consumed it and everyone else was answered
{"status": "ignored", "reason": "duplicate"} with no analysis stored, no
alert raised and no risk update.

Run from the backend directory:

    python -m pytest test_sms_event_isolation.py -v
"""
import pytest
from sqlalchemy import create_engine, inspect
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import sessionmaker

from database.engine import Base
import database.models as models
from database.models import ProcessedMessage, User

SCAM_HASH = "d4" * 32  # 64 hex chars, as the client sends


@pytest.fixture()
def session():
    engine = create_engine("sqlite://")
    Base.metadata.create_all(engine)
    maker = sessionmaker(bind=engine)
    s = maker()
    try:
        yield s
    finally:
        s.close()
        engine.dispose()


@pytest.fixture()
def two_users(session):
    a = User(name="Elder A", phone="+919800000001", password_hash="x", role="elder")
    b = User(name="Elder B", phone="+919800000002", password_hash="x", role="elder")
    session.add_all([a, b])
    session.commit()
    return a, b


def test_schema_has_user_scoped_uniqueness():
    """The constraint itself, independent of any endpoint."""
    engine = create_engine("sqlite://")
    Base.metadata.create_all(engine)
    try:
        constraints = inspect(engine).get_unique_constraints("processed_messages")
        cols = [set(c["column_names"]) for c in constraints]
        assert {"user_id", "msg_hash"} in cols, (
            "processed_messages must be unique on (user_id, msg_hash); "
            f"found {cols}"
        )
        assert {"msg_hash"} not in cols, (
            "a global unique on msg_hash blocks every user after the first"
        )
    finally:
        engine.dispose()


def test_same_scam_text_recorded_for_two_different_users(session, two_users):
    """The actual bug: one campaign, many victims, all must be protected."""
    a, b = two_users

    session.add(ProcessedMessage(user_id=a.id, msg_hash=SCAM_HASH, label="SCAM"))
    session.commit()

    session.add(ProcessedMessage(user_id=b.id, msg_hash=SCAM_HASH, label="SCAM"))
    session.commit()  # must not raise

    rows = (
        session.query(ProcessedMessage)
        .filter(ProcessedMessage.msg_hash == SCAM_HASH)
        .all()
    )
    assert {r.user_id for r in rows} == {a.id, b.id}


def test_duplicate_for_the_same_user_is_still_rejected(session, two_users):
    """Per-user idempotency must survive: no double scoring for one user."""
    a, _ = two_users
    session.add(ProcessedMessage(user_id=a.id, msg_hash=SCAM_HASH, label="SCAM"))
    session.commit()

    session.add(ProcessedMessage(user_id=a.id, msg_hash=SCAM_HASH, label="SCAM"))
    with pytest.raises(IntegrityError):
        session.commit()
    session.rollback()


def test_endpoint_lookup_is_scoped_by_user(session, two_users):
    """
    Mirrors the query in routers/risk.py::handle_sms_event. Without the
    user_id filter this returns a row for user B and the handler early
    returns "duplicate".
    """
    a, b = two_users
    session.add(ProcessedMessage(user_id=a.id, msg_hash=SCAM_HASH, label="SCAM"))
    session.commit()

    seen_by_b = (
        session.query(ProcessedMessage)
        .filter(
            ProcessedMessage.user_id == b.id,
            ProcessedMessage.msg_hash == SCAM_HASH,
        )
        .first()
    )
    assert seen_by_b is None, "user B must not inherit user A's dedup entry"

    seen_by_a = (
        session.query(ProcessedMessage)
        .filter(
            ProcessedMessage.user_id == a.id,
            ProcessedMessage.msg_hash == SCAM_HASH,
        )
        .first()
    )
    assert seen_by_a is not None


def test_risk_event_accepts_engine_fields_and_legacy_payload():
    """The new optional fields must not break an older client."""
    from schemas.schemas import SmsRiskEvent

    modern = SmsRiskEvent(
        message_hash=SCAM_HASH,
        sender="+918821004455",
        content="Share your OTP to keep the account active",
        label="SCAM",
        category="fraud",
        sender_class="personalMobile",
        action="block",
        confidence=92,
        mechanisms=["credentialHarvest", "identitySpoof"],
        explanation="category=Fraud action=block",
    )
    assert modern.confidence == 92
    assert modern.action == "block"

    legacy = SmsRiskEvent(
        message_hash=SCAM_HASH,
        sender="VM-HDFCBK",
        content="Rs.100 debited",
        label="SAFE",
    )
    assert legacy.category is None
    assert legacy.confidence is None


def test_processed_message_model_is_attributable():
    assert hasattr(models.ProcessedMessage, "user_id"), (
        "ProcessedMessage needs user_id for per-user idempotency"
    )
