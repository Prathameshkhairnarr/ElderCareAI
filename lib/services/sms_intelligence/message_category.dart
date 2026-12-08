/// Stage 1 — what kind of message is this?
///
/// Truecaller's Smart SMS sorts traffic into buckets (personal, important,
/// others, spam) rather than answering a yes/no "is this a scam" question.
/// That framing matters: once promotional mail has a bucket of its own, a
/// loud coaching-class advert stops competing with phishing for the same
/// "suspicious" label, and the fraud bucket can be kept small and precise.
///
/// Categories are assigned in priority order and are independent of fraud
/// detection — a message is categorised even when it turns out to be fraud,
/// so the guardian view can say "fraud, dressed as a delivery update".
library;

import 'fraud_mechanisms.dart';
import 'sms_verdict.dart';

class MessageCategorizer {
  MessageCategorizer._();

  static final _otpCode = RegExp(r'(?<!\d)\d{4,8}(?!\d)');
  static const _otpWords = <String>[
    'otp', 'one time password', 'one-time password', 'verification code',
    'security code', 'login code', 'auth code', 'passcode', 'is your code',
  ];

  static const _transactionWords = <String>[
    'credited', 'debited', 'withdrawn', 'deposited', 'transferred',
    'avl bal', 'available balance', 'account balance', 'closing balance',
    'txn', 'transaction', 'payment received', 'payment of', 'paid to',
    'units allotted', 'sip of', 'nav', 'statement', 'emi', 'autopay',
    'imps', 'neft', 'rtgs', 'upi', 'a/c', 'ac no', 'instalment',
  ];

  static const _deliveryWords = <String>[
    'order', 'parcel', 'shipment', 'consignment', 'awb', 'courier',
    'out for delivery', 'delivered', 'dispatched', 'shipped',
    'delivery agent', 'tracking', 'track your', 'picked up', 'rto',
  ];

  static const _serviceWords = <String>[
    'bill', 'due', 'due date', 'recharge', 'plan', 'validity', 'expires',
    'expiry', 'appointment', 'booking', 'confirmed', 'pnr', 'ticket',
    'reminder', 'certificate', 'pension', 'approved', 'application',
    'policy', 'premium', 'renew', 'maintenance', 'disconnection',
    'shutdown', 'report', 'result', 'admit card', 'kyc', 'passbook',
    'refill', 'subscription', 'installed', 'service request', 'complaint',
  ];

  static const _promoWords = <String>[
    'offer', 'off on', '% off', 'discount', 'sale', 'deal', 'coupon',
    'cashback', 'free', 'flat', 'save upto', 'save up to', 'lowest price',
    'limited time', 'hurry', 'last chance', 'buy now', 'shop now',
    'apply now', 'pre-approved', 'pre approved', 'eligible for',
    'admissions open', 'seats left', 'enroll', 'subscribe now',
    'congratulations', 'exclusive', 'launch', 'new arrival', 'upgrade to',
    'donate', 'contribute',
  ];

  /// Assign a category. [mechanisms] is used only to prefer the fraud
  /// label when fraud has already been established by the decision layer.
  static SmsCategory categorize(
    MessageFeatures f, {
    bool isFraud = false,
  }) {
    if (isFraud) return SmsCategory.fraud;

    final sender = f.sender;

    // Person-to-person: a saved contact writing prose, with none of the
    // commercial markers.
    if (sender.senderClass == SenderClass.savedContact &&
        !_hasAny(f, _transactionWords) &&
        !_hasAny(f, _deliveryWords)) {
      return SmsCategory.personal;
    }

    // OTP: a short code plus explicit code vocabulary.
    if (_hasAny(f, _otpWords) && _otpCode.hasMatch(f.text)) {
      return SmsCategory.otp;
    }

    // Delivery before transaction: delivery messages often quote an amount.
    if (_hasAny(f, _deliveryWords)) return SmsCategory.delivery;

    if (_hasAny(f, _transactionWords) && f.amounts.isNotEmpty) {
      return SmsCategory.transaction;
    }

    // Promotional before service: a promo header is authoritative, and a
    // marketing message often borrows service vocabulary ("renew now").
    if (sender.isPromotionalHeader) return SmsCategory.promotional;

    if (_hasAny(f, _serviceWords)) return SmsCategory.serviceInfo;

    if (_hasAny(f, _promoWords)) return SmsCategory.promotional;

    if (sender.senderClass == SenderClass.personalMobile ||
        sender.senderClass == SenderClass.savedContact) {
      return SmsCategory.personal;
    }

    return SmsCategory.unknown;
  }

  static bool _hasAny(MessageFeatures f, List<String> words) =>
      words.any(f.flat.contains);
}
