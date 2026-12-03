/// Stage 2 — fraud mechanism detection.
///
/// A mechanism is a concrete way the recipient loses money or identity if
/// they comply. This is the heart of the redesign.
///
/// The legacy engine scored *atmosphere*: urgency words, ALL CAPS, "Dear
/// Customer", exclamation marks, the presence of a rupee amount, the
/// presence of any unrecognised link. Every one of those appears in
/// ordinary legitimate Indian SMS, so the score crept upward on bills,
/// school fees, society dues and coaching-class ads until they crossed the
/// threshold. Measured on the corpus: 11% of legitimate messages flagged.
///
/// Here, each detector is:
///
///   * mechanism-shaped — it looks for an actionable demand, not a mood;
///   * sender-aware — a payment demand from a DLT-registered business is a
///     bill, the same demand from a 10-digit mobile is extortion;
///   * negation-aware — "bank never asks for your OTP" is the bank's own
///     anti-fraud advisory, not a credential request.
///
/// Nothing here accumulates. Each mechanism either fires or does not.
library;

import 'sender_identity.dart';
import 'sms_verdict.dart';
import 'url_intel.dart';

/// Everything the detectors need, computed once.
class MessageFeatures {
  final String text;
  final String lower;

  /// Lowercased text with punctuation collapsed to single spaces, so
  /// phrase patterns survive odd formatting.
  final String flat;

  final List<UrlInfo> urls;
  final SenderIdentity sender;

  /// 10-digit Indian mobile numbers appearing in the body.
  final List<String> bodyMobiles;

  /// Toll-free / landline numbers in the body.
  final List<String> bodyOfficialNumbers;

  /// UPI handles like `name@ybl`.
  final List<String> upiHandles;

  /// Rupee amounts found.
  final List<num> amounts;

  MessageFeatures({
    required this.text,
    required this.lower,
    required this.flat,
    required this.urls,
    required this.sender,
    required this.bodyMobiles,
    required this.bodyOfficialNumbers,
    required this.upiHandles,
    required this.amounts,
  });

  static MessageFeatures build(String body, SenderIdentity sender) {
    final lower = body.toLowerCase();
    final flat = lower.replaceAll(RegExp(r'[^a-z0-9@+]+'), ' ').trim();

    final mobiles = <String>[];
    final official = <String>[];
    for (final m in RegExp(r'(?<!\d)(\+?91[\s-]?)?(\d[\d\s-]{7,13}\d)(?!\d)')
        .allMatches(body)) {
      final digits = m.group(0)!.replaceAll(RegExp(r'[^\d]'), '');
      final national = digits.startsWith('91') && digits.length == 12
          ? digits.substring(2)
          : digits;
      if (national.length == 10 && RegExp(r'^[6-9]').hasMatch(national)) {
        mobiles.add(national);
      } else {
        official.add(national);
      }
    }

    final upi = RegExp(r'\b[a-z0-9._-]{2,}@(?:ybl|ibl|axl|okaxis|oksbi|okhdfcbank|okicici|paytm|apl|upi|sbi|hdfcbank|icici|axisbank|pnb|barodampay|fbl|idfcbank|yesg|kotak)\b')
        .allMatches(lower)
        .map((m) => m.group(0)!)
        .toList();

    final amounts = <num>[];
    for (final m in RegExp(
      r'(?:rs\.?|inr|₹)\s*([\d,]+(?:\.\d{1,2})?)',
      caseSensitive: false,
    ).allMatches(body)) {
      final v = num.tryParse(m.group(1)!.replaceAll(',', ''));
      if (v != null) amounts.add(v);
    }

    return MessageFeatures(
      text: body,
      lower: lower,
      flat: flat,
      urls: UrlIntel.extract(body),
      sender: sender,
      bodyMobiles: mobiles,
      bodyOfficialNumbers: official,
      upiHandles: upi,
      amounts: amounts,
    );
  }

  bool has(String phrase) => flat.contains(phrase);
  bool hasAny(Iterable<String> phrases) => phrases.any(flat.contains);
  bool matches(RegExp rx) => rx.hasMatch(flat);
  bool matchesAny(Iterable<RegExp> rxs) => rxs.any((r) => r.hasMatch(flat));
}

class MechanismReport {
  final Set<FraudMechanism> mechanisms;
  final List<Evidence> evidence;

  const MechanismReport(this.mechanisms, this.evidence);
}

class FraudMechanisms {
  FraudMechanisms._();

  // ─────────────────────────────────────────────────────────────────
  //  Shared vocabulary
  // ─────────────────────────────────────────────────────────────────

  /// Phrases that mean "we will never ask you for this". Their presence
  /// turns a credential *mention* into a credential *warning*.
  static const _credentialNegations = <String>[
    'never share', 'never disclose', 'do not share', 'dont share',
    'don t share', 'not share', 'never ask', 'never asks', 'never askes',
    'will not ask', 'will never ask', 'does not ask', 'doesn t ask',
    'no otp will be asked', 'no otp is required', 'no otp will be',
    'beware of fraud', 'beware of', 'report fraud',
    'kisi ko na', 'kisi ko mat', 'na batae', 'na bataye', 'mat batao',
    'share na kare', 'share nahi kare', 'kabhi na mange',
  ];

  /// Imperative requests for a secret.
  static final _credentialAsks = <RegExp>[
    // share / send / tell / give / provide / forward <secret>
    RegExp(r'\b(share|send|sent|tell|give|provide|forward|submit|confirm|verify|type|enter|fill|whatsapp|whats app|sms|mail|email)\b'
        r'(?:\s+\w+){0,4}?\s+'
        r'\b(otp|o t p|pin|mpin|upi pin|atm pin|cvv|cvc|password|passcode|'
        r'card number|card details|card no|account number|net ?banking|'
        r'netbanking (?:id|password)|aadhaar number|aadhar number|pan|'
        r'bank details|debit card|credit card|expiry)\b'),
    // <secret> ... batao / bhejo / do  (Hinglish imperative)
    RegExp(r'\b(otp|pin|mpin|cvv|password|aadhaar|aadhar|pan)\b'
        r'(?:\s+\w+){0,5}?\s+'
        r'\b(batao|bataye|bata|bhejo|bhej|bhejiye|do|dijiye|likho|daalo|dalo)\b'),
    // enter your PIN at <somewhere>
    RegExp(r'\b(enter|input|key in|punch)\b(?:\s+\w+){0,3}\s+\b(pin|otp|cvv|password)\b'),
    // "share the 9 digit code"
    RegExp(r'\b(share|send|tell|give|read out)\b(?:\s+\w+){0,4}\s+\b(code|number)\b'
        r'(?:\s+\w+){0,3}\s*(?:with|to)\b'),
  ];

  /// Recipients that make a "share the code" request legitimate.
  static final _safeCredentialRecipient = RegExp(
    r'\bdelivery\s+(agent|boy|person|partner|executive|associate)\b'
    r'|\bcourier\s+(agent|boy|person|partner|executive)\b'
    r'|\brider\b|\bdelivery\s+otp\b',
  );

  /// Destinations that are physical places. Credential harvesting needs the
  /// secret to travel to the attacker, so "submit your PAN at the nearest
  /// branch" is the opposite of an attack — it is what real institutions
  /// tell people to do. Without this distinction, every genuine KYC and
  /// e-KYC notice reads as phishing.
  static final _inPersonDestination = RegExp(
    r'\b(visit|submit|produce|carry|bring|come to|report to|go to|at the|at your)\b'
    r'[^.]{0,40}?'
    r'\b(nearest|nearby|local|home)?\s*'
    r'\b(branch|centre|center|office|shop|store|outlet|counter|kendra|'
    r'seva kendra|csc|post office|showroom|hospital|clinic|school|'
    r'treasury|court|station)\b'
    r'|\bin person\b|\bphysically\b|\bwith (?:your )?(?:id|identity|original) '
    r'(?:proof|document|documents)\b',
  );

  /// Channels that would carry a secret away from the recipient.
  static final _remoteExfilChannel = RegExp(
    r'\b(reply|revert|respond|sms|whatsapp|whats app|call|dial|click|link|'
    r'login|log in|website|portal|form|app|type|enter)\b',
  );

  /// Cash-on-delivery phrasing: a registered merchant telling the customer
  /// what to hand the courier.
  static final _codContext = RegExp(
    r'\b(cod|cash on delivery|pay on delivery|keep .{0,20}ready|'
    r'ready to pay|on arrival|at the time of delivery|'
    r'hand over to|pay the (?:delivery|courier))\b',
  );

  /// A demand that the user hand over money.
  static final _paymentDemands = <RegExp>[
    RegExp(r'\b(pay|paid|deposit|transfer|remit|send|sent)\b'
        r'(?:\s+\w+){0,4}?\s*(?:rs\.?|inr|₹)\s*[\d,]+'),
    RegExp(r'(?:rs\.?|inr|₹)\s*[\d,]+(?:\s+\w+){0,4}?\s*\b(pay|deposit|transfer|'
        r'remit|bhejo|bhej do|karo|jama)\b'),
    RegExp(r'\b(processing|registration|clearance|customs|duty|handling|'
        r'activation|unlock|release|security|refundable|service)\s+'
        r'(fee|fees|charge|charges|amount|deposit)\b'),
    RegExp(r'\b(pay|send|transfer)\b(?:\s+\w+){0,4}\s*\b(?:to|on|at)\b\s*'
        r'(?:\+?91)?[6-9]\d{9}\b'),
    RegExp(r'\b(google pay|phone ?pe|paytm|gpay|upi|bhim)\b(?:\s+\w+){0,3}\s*'
        r'\b(karo|kare|kijiye|now|immediately|turant)\b'),
    RegExp(r'\b(fees|fee|paise|paisa|rupay|rupee)\b(?:\s+\w+){0,3}\s*'
        r'\b(bharo|bhejo|bhej|do|jama|karo)\b'),
  ];

  /// "You have won / you are owed — now pay to collect." Advance-fee fraud
  /// is never legitimate regardless of who appears to send it.
  static final _rewardClaimContext = <RegExp>[
    RegExp(r'\b(won|win|winner|jackpot|lottery|lucky draw|prize|'
        r'lucky winner|bumper)\b'),
    RegExp(r'\b(jeet|jeeti|jeeta|inaam|lottery)\b'),
    RegExp(r'\b(refund|cashback|bonus|reward)\b(?:\s+\w+){0,6}\s*\b(claim|'
        r'withdraw|collect|receive|release)\b'),
    RegExp(r'\b(claim|withdraw|collect|release|receive)\b(?:\s+\w+){0,6}\s*'
        r'\b(prize|reward|amount|refund|cashback|winnings|bonus)\b'),
  ];

  /// Remote-access tooling and sideloaded apps.
  static const _remoteAccessTools = <String>[
    'anydesk', 'any desk', 'teamviewer', 'team viewer', 'quicksupport',
    'quick support', 'rustdesk', 'ammyy', 'airdroid', 'screen share',
    'screen sharing', 'remote access', 'remote desktop', 'remote support',
    'mirror your screen', 'vnc viewer', 'alpemix', 'zoho assist',
  ];

  static final _installDemand = RegExp(
    r'\b(install|download|upgrade|update)\b(?:\s+\w+){0,5}\s*'
    r'\b(app|apk|application|software|tool)\b'
    r'|\b(app|apk)\b(?:\s+\w+){0,3}\s*\b(install|download)\b',
  );

  /// Requests to ring a human about a financial/official matter.
  static final _callbackDemand = RegExp(
    r'\b(call|calling|dial|ring|contact|reach|whatsapp|whats app|'
    r'message us|text us)\b',
  );

  /// Named institutions that are impersonated. Generic words like "bank"
  /// alone are handled separately and more cautiously.
  static const _namedAuthorities = <String>[
    'sbi', 'state bank', 'hdfc', 'icici', 'axis bank', 'kotak', 'yes bank',
    'punjab national', 'pnb', 'bank of baroda', 'canara', 'union bank',
    'indusind', 'idbi', 'paytm', 'phonepe', 'phone pe', 'google pay',
    'amazon', 'flipkart', 'myntra',
    'uidai', 'aadhaar', 'aadhar', 'income tax', 'incometax', 'it department',
    'epfo', 'provident fund', 'trai', 'rbi', 'reserve bank', 'npci',
    'gst', 'customs', 'cbi', 'police', 'cyber cell', 'enforcement directorate',
    'mseb', 'electricity board', 'discom', 'indane', 'hp gas', 'bharat gas',
    'india post', 'indiapost', 'passport office', 'irctc',
  ];

  /// Role claims that only a commercial sender could make.
  static const _authorityRoles = <String>[
    'bank officer', 'bank official', 'verification officer',
    'customer care', 'customer support', 'customer service',
    'help desk', 'helpdesk', 'bank executive', 'our executive',
    'bank representative', 'security team', 'fraud department',
    'bank se bol', 'bank se baat', 'manager bol', 'officer bol',
    'calling from', 'bol raha hoon', 'bol rahi hoon',
  ];

  // ─────────────────────────────────────────────────────────────────
  //  Detection
  // ─────────────────────────────────────────────────────────────────

  static MechanismReport detect(MessageFeatures f) {
    final found = <FraudMechanism>{};
    final evidence = <Evidence>[];

    void fire(FraudMechanism m, String code, String detail) {
      found.add(m);
      evidence.add(Evidence(code, detail));
    }

    final sender = f.sender;
    final senderUntrusted = sender.senderClass.isUntrusted;
    final senderCommercial = sender.senderClass.isCommercial;

    // ── M1 credential harvest ───────────────────────────────────────
    final askMatch = _credentialAsks.firstWhere(
      (rx) => rx.hasMatch(f.flat),
      orElse: () => RegExp(r'(?!x)x'),
    );
    final hasAsk = askMatch.hasMatch(f.flat);

    if (hasAsk) {
      final negated = f.hasAny(_credentialNegations);
      final safeRecipient = _safeCredentialRecipient.hasMatch(f.flat);

      final inPersonOnly = _inPersonDestination.hasMatch(f.flat) &&
          !_remoteExfilChannel.hasMatch(f.flat) &&
          f.urls.isEmpty &&
          f.bodyMobiles.isEmpty;

      if (negated && senderCommercial) {
        evidence.add(const Evidence('credential_advisory',
            'mentions OTP/PIN inside an explicit do-not-share warning'));
      } else if (safeRecipient && senderCommercial) {
        evidence.add(const Evidence('credential_delivery_otp',
            'asks to share a code with a delivery agent, from a registered sender'));
      } else if (inPersonOnly && senderCommercial) {
        evidence.add(const Evidence('credential_in_person',
            'directs the recipient to a physical branch or centre, with no '
            'remote channel to exfiltrate the credential'));
      } else {
        fire(FraudMechanism.credentialHarvest, 'credential_ask',
            'asks the recipient to reveal a secret');
      }
    }

    // ── M2 payment inducement ───────────────────────────────────────
    final hasPaymentDemand = _paymentDemands.any((rx) => rx.hasMatch(f.flat));
    final hasRewardClaim = _rewardClaimContext.any((rx) => rx.hasMatch(f.flat));

    if (hasPaymentDemand || (hasRewardClaim && f.upiHandles.isNotEmpty)) {
      if (hasRewardClaim) {
        // Pay-to-collect-a-windfall. No legitimate sender does this.
        fire(FraudMechanism.paymentInducement, 'advance_fee',
            'demands payment to release a prize, refund or reward');
      } else if (senderUntrusted) {
        fire(FraudMechanism.paymentInducement, 'payment_to_untrusted',
            'demands money from a sender with no commercial authority');
      } else if (f.bodyMobiles.isNotEmpty &&
          f.upiHandles.isEmpty &&
          _paymentToPersonalNumber(f) &&
          !(_codContext.hasMatch(f.flat) || _safeCredentialRecipient.hasMatch(f.flat))) {
        fire(FraudMechanism.paymentInducement, 'payment_to_mobile',
            'directs payment to a personal mobile number');
      } else if (f.bodyMobiles.isNotEmpty && _paymentToPersonalNumber(f)) {
        evidence.add(const Evidence('cash_on_delivery',
            'payment handed to a delivery agent, from a registered merchant'));
      } else {
        // A registered business asking to settle a bill. Normal commerce.
        evidence.add(const Evidence('billing_request',
            'payment request from a registered commercial sender'));
      }
    }

    // ── M3 remote access / sideloaded app ───────────────────────────
    final tool = _remoteAccessTools.firstWhere(
      (t) => f.flat.contains(t),
      orElse: () => '',
    );
    final apkUrl = f.urls.where((u) => u.isApk).toList();

    if (tool.isNotEmpty) {
      fire(FraudMechanism.remoteAccessOrApk, 'remote_access_tool',
          'asks the recipient to install remote-control software ($tool)');
    } else if (apkUrl.isNotEmpty) {
      fire(FraudMechanism.remoteAccessOrApk, 'apk_sideload',
          'links directly to an installable package (${apkUrl.first.host})');
    } else if (_installDemand.hasMatch(f.flat) && senderUntrusted) {
      fire(FraudMechanism.remoteAccessOrApk, 'install_demand',
          'untrusted sender asks the recipient to install an app');
    }

    // ── M4 hostile link ─────────────────────────────────────────────
    for (final u in f.urls) {
      if (UrlIntel.isStructurallyHostile(u)) {
        final brand = UrlIntel.brandLookalike(u);
        fire(
          FraudMechanism.hostileLink,
          brand != null ? 'brand_lookalike_domain' : 'hostile_domain',
          brand != null
              ? '${u.host} imitates $brand'
              : '${u.host} uses a high-abuse domain',
        );
        break;
      }
    }
    if (!found.contains(FraudMechanism.hostileLink)) {
      // Shorteners and cheap TLDs: only meaningful from a sender with no
      // commercial standing. Zomato and the local kirana both send bit.ly.
      final weak = f.urls.firstWhere(
        (u) => u.isShortener || UrlIntel.isWeakTld(u),
        orElse: () => const UrlInfo(
          url: '', host: '', registrable: '', tld: '',
          subdomainDepth: 0, isIpLiteral: false,
          isShortener: false, isApk: false,
        ),
      );
      if (weak.host.isNotEmpty && senderUntrusted) {
        fire(FraudMechanism.hostileLink, 'opaque_link_untrusted_sender',
            '${weak.host} from a sender with no commercial authority');
      }
    }

    // ── M5 callback harvest ─────────────────────────────────────────
    final claimedAuthority = _claimedAuthority(f);
    if (f.bodyMobiles.isNotEmpty &&
        _callbackDemand.hasMatch(f.flat) &&
        claimedAuthority != null) {
      fire(FraudMechanism.callbackHarvest, 'callback_personal_number',
          'asks the recipient to call ${f.bodyMobiles.first} about a '
          '$claimedAuthority matter');
    }

    // ── M6 identity spoof ───────────────────────────────────────────
    if (claimedAuthority != null && senderUntrusted) {
      fire(FraudMechanism.identitySpoof, 'authority_from_untrusted_sender',
          'claims to be $claimedAuthority but was sent from '
          '${sender.senderClass.name}');
    } else if (sender.brandClaim != null && found.isNotEmpty) {
      // A header that resembles a brand is only damning once the body has
      // already shown a mechanism. Legitimate brands run many sibling
      // headers we cannot enumerate, so resemblance alone stays neutral.
      fire(FraudMechanism.identitySpoof, 'lookalike_header',
          'header ${sender.raw} resembles ${sender.brandClaim} but is not a '
          'registered header for it');
    }

    return MechanismReport(found, evidence);
  }

  /// Does the body claim to speak for a named institution or an official
  /// role? Returns the claim for the evidence trail.
  static String? _claimedAuthority(MessageFeatures f) {
    for (final a in _namedAuthorities) {
      if (f.flat.contains(a)) return a;
    }
    for (final r in _authorityRoles) {
      if (f.flat.contains(r)) return r;
    }
    return null;
  }

  /// True when the payment instruction points at a personal mobile rather
  /// than a merchant channel.
  static bool _paymentToPersonalNumber(MessageFeatures f) {
    for (final n in f.bodyMobiles) {
      final escaped = RegExp.escape(n);
      final rx = RegExp(
        r'\b(pay|send|transfer|deposit|bhejo|bhej|karo|jama)\b[^.]{0,40}$escaped',
      );
      if (rx.hasMatch(f.flat)) return true;
      final rx2 = RegExp(
        '$escaped' r'[^.]{0,30}\b(pay|google pay|phone ?pe|paytm|upi|gpay)\b',
      );
      if (rx2.hasMatch(f.flat)) return true;
    }
    return false;
  }
}
