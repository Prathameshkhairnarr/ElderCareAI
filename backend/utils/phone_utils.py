import re

def phone_matches(column, phone: str):
    """Match existing local or country-prefixed phone records without rewriting them."""
    from sqlalchemy import func
    value = column
    for separator in (' ', '+', '-', '(', ')', '.'):
        value = func.replace(value, separator, '')
    return func.substr(value, -10) == normalize_phone(phone)

def normalize_phone(phone: str) -> str:
    """
    Normalizes a phone number by removing all non-digits and taking the last 10 digits.
    This ensures consistency across registration, login, and guardian linking.
    """
    if not phone:
        return ""
    # Remove non-digits
    digits = re.sub(r'[^\d]', '', phone)
    # Take last 10 (standard 10-digit mobile format without country code)
    if len(digits) > 10:
        return digits[-10:]
    return digits
