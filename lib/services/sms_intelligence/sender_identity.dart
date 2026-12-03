/// Stage 0 — sender identity.
///
/// In India every legitimate commercial SMS is routed through TRAI's DLT
/// registry and arrives with a registered header: a 2-character
/// operator/circle prefix, a 6-character entity name, and since May 2025 an
/// optional category suffix (-P promotional, -S service, -T transactional,
/// -G government). For example `VM-HDFCBK-S`.
///
/// A business cannot legally send commercial SMS from an ordinary 10-digit
/// mobile. So a message claiming to be from a bank, arriving from a mobile
/// number, is a spoof by construction — no text analysis needed. That single
/// structural fact is worth more than every keyword list in the codebase,
/// and it is what the legacy classifier threw away by scoring content first.
///
/// What this layer deliberately does NOT do: declare a sender fraudulent on
/// its own. A static whitelist can never hold India's millions of registered
/// entities, so "not in our list" must stay neutral. Brand resemblance is
/// reported as a [SenderIdentity.brandClaim] prior for the decision layer to
/// combine with content evidence — never as a verdict by itself. Resolving
/// lookalikes properly needs a server-side verified-sender registry, which
/// is what Truecaller's Message IDs are.
library;

import 'dart:convert';
import 'package:flutter/services.dart' show rootBundle;
import 'sms_verdict.dart';

class SenderIdentity {
  /// Trust class of the sender.
  final SenderClass senderClass;

  /// Sender string as received.
  final String raw;

  /// Normalized key for reputation storage.
  final String key;

  /// The 6-character entity name from a DLT header, if this is one.
  final String? dltEntity;

  /// TRAI category suffix: 'P', 'S', 'T' or 'G'.
  final String? dltCategory;

  /// Set when the entity name resembles a known brand but is NOT the
  /// registered header for it. A prior, not a verdict: legitimate brands
  /// run many sibling headers (SBIINB, SBIOTP, SBICRD) and we cannot know
  /// them all.
  final String? brandClaim;

  /// True when the entity name matched our verified list exactly.
  final bool entityVerified;

  const SenderIdentity({
    required this.senderClass,
    required this.raw,
    required this.key,
    required this.entityVerified,
    this.dltEntity,
    this.dltCategory,
    this.brandClaim,
  });

  /// Promotional headers are allowed to be loud and use link shorteners.
  bool get isPromotionalHeader => dltCategory == 'P';

  /// Government headers carry real authority.
  bool get isGovernmentHeader => dltCategory == 'G';

  @override
  String toString() => 'SenderIdentity(${senderClass.name}, entity=$dltEntity, '
      'cat=$dltCategory, verified=$entityVerified, brandClaim=$brandClaim)';
}

class SenderResolver {
  SenderResolver._();

  // ── DLT header shape ──
  // XX-ENTITY or XX-ENTITY-C  (C = P|S|T|G)
  static final _dltPattern = RegExp(
    r'^([A-Z]{2})[-\s]([A-Z0-9]{2,10})(?:[-\s]([PSTG]))?$',
  );

  // Some operators deliver the header without the prefix hyphen.
  static final _bareEntityPattern = RegExp(r'^([A-Z]{4,10})(?:[-\s]([PSTG]))?$');

  static final _indianMobile = RegExp(r'^(?:\+?91)?([6-9]\d{9})$');
  static final _shortCode = RegExp(r'^\d{3,6}$');

  // ── Verified entity list ──
  static Set<String> _verifiedEntities = _fallbackEntities;
  static Set<String> _userPromoted = <String>{};
  static bool _loaded = false;

  /// Brand tokens used only to detect resemblance. Deliberately short list
  /// of the brands actually impersonated in Indian SMS fraud.
  static const _brandTokens = <String>{
    'SBI', 'HDFC', 'ICICI', 'AXIS', 'KOTAK', 'YESBNK', 'INDUS',
    'PNB', 'CANARA', 'UNIONB', 'BARODA', 'IDBI',
    'PAYTM', 'PHONEPE', 'GPAY', 'AMAZON', 'FLIPKART', 'MYNTRA',
    'UIDAI', 'AADHAR', 'IRCTC', 'EPFO', 'INCOMETX', 'ITDEPT',
    'RBI', 'TRAI', 'NPCI', 'GSTN', 'COWIN',
    'AIRTEL', 'JIO', 'VODAFO', 'BSNL',
  };

  /// Load the verified entity list from assets. Safe to call repeatedly.
  static Future<void> load({Set<String>? promoted}) async {
    if (promoted != null) _userPromoted = promoted.map(_normalizeEntity).toSet();
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = await rootBundle.loadString('assets/carrier_headers.json');
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final out = <String>{};
      for (final entry in data.entries) {
        if (entry.key.startsWith('_')) continue;
        if (entry.key == 'informational_templates') continue;
        final v = entry.value;
        if (v is List) {
          for (final item in v) {
            if (item is String && item.trim().isNotEmpty) {
              out.add(_normalizeEntity(item));
            }
          }
        }
      }
      if (out.isNotEmpty) _verifiedEntities = out;
    } catch (_) {
      // Keep the fallback set.
    }
  }

  /// For tests: install a list without touching assets.
  static void seedForTest(Set<String> entities) {
    _verifiedEntities = entities.map(_normalizeEntity).toSet();
    _loaded = true;
  }

  static void addPromoted(String header) {
    final id = resolve(header);
    final e = id.dltEntity;
    if (e != null) _userPromoted = {..._userPromoted, e};
  }

  static String _normalizeEntity(String s) =>
      s.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  /// Classify a sender string.
  static SenderIdentity resolve(String? sender, {bool isContact = false}) {
    final raw = (sender ?? '').trim();

    if (raw.isEmpty) {
      return const SenderIdentity(
        senderClass: SenderClass.unknown,
        raw: '',
        key: 'unknown',
        entityVerified: false,
      );
    }

    // A saved contact outranks everything else for person-to-person
    // messages, but must not launder a commercial header: if the sender is
    // a DLT header we still classify it as such.
    final upper = raw.toUpperCase();
    final digitsOnly = raw.replaceAll(RegExp(r'[^\d+]'), '');

    // ── Numeric senders ──
    if (RegExp(r'^\+?\d+$').hasMatch(digitsOnly) && digitsOnly.isNotEmpty) {
      final mobile = _indianMobile.firstMatch(digitsOnly.replaceAll('+', ''));
      if (mobile != null) {
        final national = mobile.group(1)!;
        return SenderIdentity(
          senderClass:
              isContact ? SenderClass.savedContact : SenderClass.personalMobile,
          raw: raw,
          key: '91$national',
          entityVerified: false,
        );
      }
      final bare = digitsOnly.replaceAll('+', '');
      if (_shortCode.hasMatch(bare)) {
        return SenderIdentity(
          senderClass:
              isContact ? SenderClass.savedContact : SenderClass.shortCode,
          raw: raw,
          key: bare,
          entityVerified: false,
        );
      }
      if (raw.startsWith('+')) {
        return SenderIdentity(
          senderClass:
              isContact ? SenderClass.savedContact : SenderClass.international,
          raw: raw,
          key: bare,
          entityVerified: false,
        );
      }
      return SenderIdentity(
        senderClass: isContact ? SenderClass.savedContact : SenderClass.unknown,
        raw: raw,
        key: bare,
        entityVerified: false,
      );
    }

    // ── DLT header ──
    String? entity;
    String? category;

    final m = _dltPattern.firstMatch(upper);
    if (m != null) {
      entity = m.group(2);
      category = m.group(3);
    } else {
      final b = _bareEntityPattern.firstMatch(upper);
      if (b != null) {
        entity = b.group(1);
        category = b.group(2);
      }
    }

    if (entity == null) {
      return SenderIdentity(
        senderClass: isContact ? SenderClass.savedContact : SenderClass.unknown,
        raw: raw,
        key: _normalizeEntity(upper),
        entityVerified: false,
      );
    }

    final normEntity = _normalizeEntity(entity);
    final verified = _verifiedEntities.contains(normEntity) ||
        _userPromoted.contains(normEntity);

    // Brand resemblance, computed only for unverified entities.
    String? brandClaim;
    if (!verified) {
      for (final token in _brandTokens) {
        if (normEntity == token) continue;
        if (normEntity.startsWith(token) || normEntity.contains(token)) {
          brandClaim = token;
          break;
        }
      }
      brandClaim ??= _nearestBrandByEdit(normEntity);
    }

    return SenderIdentity(
      senderClass:
          verified ? SenderClass.dltVerified : SenderClass.dltRegistered,
      raw: raw,
      key: normEntity,
      dltEntity: normEntity,
      dltCategory: category,
      brandClaim: brandClaim,
      entityVerified: verified,
    );
  }

  /// A verified entity one edit away is a strong resemblance signal:
  /// HDFCBNK vs HDFCBK, ICICBK vs ICICIB.
  static String? _nearestBrandByEdit(String entity) {
    if (entity.length < 5) return null;
    for (final known in _verifiedEntities) {
      if (known.length < 5) continue;
      if ((known.length - entity.length).abs() > 1) continue;
      if (_editDistanceAtMost1(entity, known)) return known;
    }
    return null;
  }

  /// True when `a` and `b` differ by at most one insert, delete or
  /// substitution. Cheaper and more predictable than full Levenshtein.
  static bool _editDistanceAtMost1(String a, String b) {
    if (a == b) return false; // identical is not a lookalike
    final la = a.length, lb = b.length;
    if ((la - lb).abs() > 1) return false;

    if (la == lb) {
      var diff = 0;
      for (var i = 0; i < la; i++) {
        if (a[i] != b[i] && ++diff > 1) return false;
      }
      return diff == 1;
    }

    // One is longer by exactly 1 — check single-insert alignment.
    final shorter = la < lb ? a : b;
    final longer = la < lb ? b : a;
    var i = 0, j = 0, skips = 0;
    while (i < shorter.length && j < longer.length) {
      if (shorter[i] == longer[j]) {
        i++;
        j++;
      } else {
        if (++skips > 1) return false;
        j++;
      }
    }
    return true;
  }

  /// Minimal fallback used when the asset is unavailable.
  static const _fallbackEntities = <String>{
    'AIRTEL', 'JIO', 'BSNL', 'VODAFO', 'VIIND', 'MTNL',
    'SBIINB', 'SBIPSG', 'SBIOTP', 'PNBSMS', 'BOBIMT', 'CANBNK', 'UNIONB',
    'HDFCBK', 'ICICIB', 'AXISBK', 'KOTAKB', 'YESBNK', 'INDUSB', 'IDBIBK',
    'PAYTMB', 'PHONEPE', 'GPAY', 'AMAZON', 'FLIPKRT', 'MYNTRA',
    'UIDAI', 'IRCTC', 'EPFOHO', 'RBI', 'NPCI', 'ITDEPT',
    'MSEDCL', 'BESCOM', 'INDANE', 'HPGAS',
    'EKART', 'DELHVR', 'ZOMATO', 'SWIGGY',
  };
}
