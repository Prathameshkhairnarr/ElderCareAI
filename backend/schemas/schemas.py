"""
Pydantic schemas for request / response validation.
"""
from datetime import datetime
from typing import List, Optional
from pydantic import BaseModel, Field


# ── Auth ──────────────────────────────────────────────

class RegisterRequest(BaseModel):
    name: str = Field(..., min_length=1, max_length=120)
    phone: str = Field(..., min_length=10, max_length=20)
    password: str = Field(..., min_length=4)
    role: str = Field(default="elder", pattern="^(elder|guardian|child|admin)$")


class LoginRequest(BaseModel):
    phone: str
    password: str


class TokenResponse(BaseModel):
    access_token: str
    token_type: str = "bearer"
    user: "UserOut"


class UserOut(BaseModel):
    id: int
    name: str
    phone: str
    role: str
    is_active: bool = True
    is_phone_verified: bool = True
    profile_photo: Optional[str] = None
    created_at: datetime
    last_login_at: Optional[datetime] = None

    class Config:
        from_attributes = True


class ChangePinRequest(BaseModel):
    current_pin: str = Field(..., min_length=4)
    new_pin: str = Field(..., min_length=4)


class ResetPinRequest(BaseModel):
    phone: str = Field(..., min_length=10, max_length=20)
    new_pin: str = Field(..., min_length=4)


class ProfilePhotoRequest(BaseModel):
    photo: str = Field(..., min_length=1)  # Base64 encoded image


# ── SMS Analysis ──────────────────────────────────────

class SmsRequest(BaseModel):
    message: str = Field(..., min_length=1)
    sender: Optional[str] = None
    timestamp: Optional[datetime] = None
    is_repeated: bool = False


class SmsResponse(BaseModel):
    id: int
    is_scam: bool
    confidence: int
    category: str
    explanation: str
    previously_analyzed: bool = False
    created_at: datetime

    class Config:
        from_attributes = True


# ── Call / Voice Analysis ─────────────────────────────

class CallRequest(BaseModel):
    transcript: str = Field(..., min_length=1)


class CallResponse(BaseModel):
    id: int
    is_scam: bool
    confidence: int
    category: str
    explanation: str
    created_at: datetime

    class Config:
        from_attributes = True


# ── Risk Score ────────────────────────────────────────

class RiskResponse(BaseModel):
    score: int
    level: str
    details: str
    active_threats: int = 0
    last_scam_at: Optional[datetime] = None
    is_vulnerable: bool = False


class SmsRiskEvent(BaseModel):
    message_hash: str
    sender: str
    content: str

    # Coarse legacy label, kept so older clients keep working.
    label: str = Field(..., pattern="^(SAFE|SCAM|PHISHING_LINK)$")

    # Fields sent by the on-device SMS intelligence engine. Optional so a
    # client built before the engine landed still validates.
    category: Optional[str] = Field(
        None, max_length=32,
        description="otp | transaction | delivery | serviceInfo | promotional "
                    "| personal | fraud | unknown",
    )
    sender_class: Optional[str] = Field(None, max_length=32)
    action: Optional[str] = Field(
        None, pattern="^(ignore|categorize|watch|warn|block)$"
    )
    confidence: Optional[int] = Field(None, ge=0, le=100)
    mechanisms: Optional[List[str]] = Field(None, max_length=10)
    explanation: Optional[str] = Field(None, max_length=1000)


# ── Alert ─────────────────────────────────────────────

class AlertOut(BaseModel):
    id: int
    alert_type: str
    title: str
    details: str
    severity: str
    is_read: bool
    created_at: datetime

    class Config:
        from_attributes = True


# ── SOS ───────────────────────────────────────────────

class SosRequest(BaseModel):
    latitude: Optional[float] = None
    longitude: Optional[float] = None
    message: Optional[str] = "Emergency SOS triggered"
    idempotency_key: Optional[str] = None


class SosResponse(BaseModel):
    id: int
    message: str
    created_at: datetime

    class Config:
        from_attributes = True


# ── SMS History (with risk linkage) ───────────────────

class SmsHistoryItem(BaseModel):
    id: int
    message: str
    is_scam: bool
    confidence: int
    category: str
    explanation: str
    risk_entry_id: Optional[int] = None
    is_resolved: bool = False
    created_at: datetime

    class Config:
        from_attributes = True


class RiskEntryOut(BaseModel):
    id: int
    source_type: str
    source_id: str
    status: str
    risk_score_contribution: int
    created_at: datetime
    resolved_at: Optional[datetime]

    class Config:
        from_attributes = True


class RiskStateResponse(BaseModel):
    current_score: int
    active_threats: int
    last_scam_at: Optional[datetime]


class FalsePositiveRequest(BaseModel):
    sender_header: Optional[str] = None
    message_hash: str
    message_content: Optional[str] = None
    false_positive: bool = True


class FalsePositiveResponse(BaseModel):
    status: str
    message: str
    promoted_to_whitelist: bool = False
    sender_header: Optional[str] = None


# Resolve forward reference
TokenResponse.model_rebuild()
