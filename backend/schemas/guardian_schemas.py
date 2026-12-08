"""
Guardian schemas.
"""
from typing import Optional, List
from datetime import datetime
from pydantic import BaseModel, Field, field_validator
from .schemas import AlertOut

class GuardianCreate(BaseModel):
    name: str = Field(..., min_length=1, max_length=100)
    phone: str = Field(..., min_length=10, max_length=20)
    email: Optional[str] = None
    is_primary: bool = False

class GuardianResponse(BaseModel):
    id: int
    user_id: int
    name: str
    phone: str
    email: Optional[str]
    is_primary: bool
    created_at: datetime

    class Config:
        from_attributes = True

class ElderStats(BaseModel):
    elder_id: int
    elder_name: str
    elder_phone: str
    elder_photo: Optional[str] = None
    risk_score: int
    last_sos_at: Optional[datetime]
    unread_alerts_count: int
    recent_alerts: List[AlertOut]

class GuardianDashboardResponse(BaseModel):
    elders: List[ElderStats]

class ScamLogOut(BaseModel):
    id: int
    type: str
    content: str
    is_scam: bool
    confidence: int
    category: str
    explanation: str
    created_at: datetime

class LinkElderRequest(BaseModel):
    elder_phone: str

    @field_validator('elder_phone')
    @classmethod
    def valid_phone(cls, value):
        import re
        digits = re.sub(r'\D', '', value)
        if len(digits) != 10 and not (len(digits) == 12 and digits.startswith('91')):
            raise ValueError('Enter a 10-digit mobile number, optionally with +91.')
        return digits[-10:]
