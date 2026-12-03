/// URL intelligence: extract links and decide whether any of them is
/// actually hostile.
///
/// The legacy classifier treated "message contains a link we don't
/// recognise" as a +25/+40 scam signal. That is wrong in India, where small
/// businesses, clinics, housing societies and regional utilities all send
/// legitimate links from domains no bundled list will ever contain, and
/// where even Zomato sends bit.ly links. A link is evidence of hostility
/// only when its *shape* betrays it — a brand lookalike, a high-abuse TLD,
/// a raw APK, an IP literal — or when the message's claimed identity and
/// the link's domain disagree.
library;

class UrlInfo {
  final String url;

  /// Host as written, lowercased.
  final String host;

  /// Registrable domain, e.g. `verify-user.xyz` from
  /// `icici-bank.in.verify-user.xyz`.
  final String registrable;

  /// Effective TLD, e.g. `xyz`, `co.in`.
  final String tld;

  /// Number of labels before the registrable domain.
  final int subdomainDepth;

  final bool isIpLiteral;
  final bool isShortener;
  final bool isApk;

  const UrlInfo({
    required this.url,
    required this.host,
    required this.registrable,
    required this.tld,
    required this.subdomainDepth,
    required this.isIpLiteral,
    required this.isShortener,
    required this.isApk,
  });
}

class UrlIntel {
  UrlIntel._();

  static final _urlPattern = RegExp(
    r'(?:https?://|www\.)[^\s<>"]+'
    r'|\b[a-z0-9][a-z0-9\-]{0,40}(?:\.[a-z0-9\-]{1,30})+\.'
    r'(?:com|in|net|org|co|io|me|xyz|top|click|cfd|site|online|icu|buzz|sbs|rest|link|live|info|biz|shop|store|app|dev|page|fun|vip|work|gov|edu|apk)'
    r'(?:/[^\s<>"]*)?',
    caseSensitive: false,
  );

  /// Two-level public suffixes we care about in India.
  static const _twoLevelSuffixes = <String>{
    'co.in', 'net.in', 'org.in', 'gov.in', 'nic.in', 'ac.in', 'edu.in',
    'res.in', 'co.uk', 'com.au', 'co.jp',
  };

  /// TLDs with very high abuse rates and near-zero legitimate Indian
  /// business use. A link on one of these is hostile on its own.
  static const hostileTlds = <String>{
    'xyz', 'top', 'click', 'cfd', 'icu', 'buzz', 'sbs', 'rest', 'bar',
    'cam', 'cyou', 'quest', 'monster', 'surf', 'uno', 'kim', 'wang',
    'loan', 'mom', 'lol', 'beauty', 'hair', 'skin', 'makeup', 'autos',
    'bond', 'christmas', 'country', 'gq', 'cf', 'tk', 'ml', 'ga',
  };

  /// TLDs that are cheap and often abused but also have real use. Hostile
  /// only in combination with another signal.
  static const weakTlds = <String>{
    'site', 'online', 'fun', 'vip', 'live', 'website', 'space', 'store',
    'shop', 'pro', 'link', 'info', 'biz', 'page', 'host', 'press',
  };

  static const shorteners = <String>{
    'bit.ly', 'tinyurl.com', 'goo.gl', 't.co', 'ow.ly', 'is.gd', 'buff.ly',
    'cutt.ly', 'rb.gy', 'rebrand.ly', 'shorturl.at', 'tiny.cc', 'bitly.com',
    'wa.me', 'chat.whatsapp.com', 'linktr.ee',
  };

  /// Official domains of the brands most often impersonated in India, plus
  /// the global services an elder legitimately receives links from.
  static const trustedDomains = <String>{
    // Banks
    'hdfcbank.com', 'onlinesbi.com', 'onlinesbi.sbi', 'sbi.co.in',
    'icicibank.com', 'axisbank.com', 'kotak.com', 'yesbank.in',
    'indusind.com', 'idbibank.in', 'pnbindia.in', 'bankofbaroda.in',
    'canarabank.com', 'unionbankofindia.co.in', 'bankofmaharashtra.in',
    'saraswatbank.com', 'federalbank.co.in', 'rblbank.com', 'aubank.in',
    // Payments
    'paytm.com', 'phonepe.com', 'pay.google.com', 'gpay.app',
    'npci.org.in', 'upi.npci.org.in', 'cred.club', 'razorpay.com',
    // Commerce
    'amazon.in', 'amazon.com', 'flipkart.com', 'myntra.com', 'meesho.com',
    'zomato.com', 'swiggy.com', 'blinkit.com', 'jiomart.com', 'bigbasket.com',
    'delhivery.com', 'shiprocket.in', 'ekartlogistics.com', 'indiapost.gov.in',
    // Telecom
    'airtel.in', 'jio.com', 'myvi.in', 'bsnl.co.in',
    // Government
    'uidai.gov.in', 'myaadhaar.uidai.gov.in', 'incometax.gov.in',
    'epfindia.gov.in', 'irctc.co.in', 'gst.gov.in', 'trai.gov.in',
    'cowin.gov.in', 'nic.in', 'india.gov.in', 'mygov.in',
    // Utilities
    'mahadiscom.in', 'bescom.co.in', 'tatapower.com', 'adanielectricity.com',
    'indane.co.in', 'hpgas.co.in', 'ebharatgas.com',
    // Insurance / finance
    'licindia.in', 'starhealth.in', 'bajajfinserv.in', 'camsonline.com',
    'hdfclife.com', 'iciciprulife.com', 'policybazaar.com',
    // Health / misc
    'apollohospitals.com', 'practo.com', 'mahadiscom.com', 'actcorp.in',
    // Global
    'google.com', 'photos.google.com', 'youtube.com', 'microsoft.com',
    'apple.com', 'whatsapp.com', 'facebook.com', 'instagram.com',
    'netflix.com', 'hotstar.com', 'paypal.com', 'linkedin.com',
  };

  /// Brand name → the domain tokens that legitimately carry it. Used to
  /// detect `hdfc-secure.site` style lookalikes.
  static const brandDomainTokens = <String, Set<String>>{
    'hdfc': {'hdfcbank.com', 'hdfclife.com', 'hdfcsec.com', 'hdfcfund.com'},
    'sbi': {'onlinesbi.com', 'onlinesbi.sbi', 'sbi.co.in', 'sbicard.com',
            'sbilife.co.in', 'sbimf.com'},
    'icici': {'icicibank.com', 'iciciprulife.com', 'icicilombard.com',
              'icicidirect.com'},
    'axis': {'axisbank.com', 'axismf.com'},
    'kotak': {'kotak.com', 'kotaklife.com'},
    'paytm': {'paytm.com', 'paytmbank.com', 'paytmmall.com'},
    'phonepe': {'phonepe.com'},
    'amazon': {'amazon.in', 'amazon.com'},
    'flipkart': {'flipkart.com'},
    'aadhaar': {'uidai.gov.in', 'myaadhaar.uidai.gov.in'},
    'uidai': {'uidai.gov.in', 'myaadhaar.uidai.gov.in'},
    'irctc': {'irctc.co.in', 'irctctourism.com'},
    'epfo': {'epfindia.gov.in'},
    'trai': {'trai.gov.in'},
    'rbi': {'rbi.org.in'},
    'npci': {'npci.org.in'},
    'indiapost': {'indiapost.gov.in'},
    'airtel': {'airtel.in'},
    'jio': {'jio.com', 'jiomart.com'},
  };

  // ── Extraction ──

  static List<UrlInfo> extract(String text) {
    final out = <UrlInfo>[];
    final seen = <String>{};
    for (final m in _urlPattern.allMatches(text)) {
      var raw = m.group(0)!;
      // Strip trailing sentence punctuation.
      raw = raw.replaceFirst(RegExp(r'[.,;:!?)\]}>"’]+$'), '');
      if (raw.isEmpty) continue;
      final info = _parse(raw);
      if (info == null) continue;
      if (!seen.add(info.url)) continue;
      out.add(info);
    }
    return out;
  }

  static UrlInfo? _parse(String raw) {
    var work = raw.trim();
    if (!work.contains('://')) work = 'http://$work';

    Uri uri;
    try {
      uri = Uri.parse(work);
    } catch (_) {
      return null;
    }
    var host = uri.host.toLowerCase();
    if (host.isEmpty) return null;
    if (host.startsWith('www.')) host = host.substring(4);

    final isIp = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(host);
    final labels = host.split('.');
    if (!isIp && labels.length < 2) return null;

    String registrable;
    String tld;
    if (isIp) {
      registrable = host;
      tld = '';
    } else {
      final lastTwo = labels.length >= 2
          ? '${labels[labels.length - 2]}.${labels.last}'
          : host;
      if (_twoLevelSuffixes.contains(lastTwo) && labels.length >= 3) {
        tld = lastTwo;
        registrable = '${labels[labels.length - 3]}.$lastTwo';
      } else {
        tld = labels.last;
        registrable = lastTwo;
      }
    }

    final depth = isIp
        ? 0
        : (host.split('.').length - registrable.split('.').length);

    return UrlInfo(
      url: raw,
      host: host,
      registrable: registrable,
      tld: tld,
      subdomainDepth: depth < 0 ? 0 : depth,
      isIpLiteral: isIp,
      isShortener: shorteners.contains(registrable),
      isApk: uri.path.toLowerCase().endsWith('.apk') ||
          raw.toLowerCase().endsWith('.apk'),
    );
  }

  // ── Trust checks ──

  static bool isTrusted(UrlInfo u) {
    if (trustedDomains.contains(u.registrable)) return true;
    if (trustedDomains.contains(u.host)) return true;
    // A trusted registrable domain with any subdomain is still trusted.
    for (final t in trustedDomains) {
      if (u.host == t || u.host.endsWith('.$t')) return true;
    }
    return false;
  }

  /// Hostile on shape alone, regardless of who sent it.
  static bool isStructurallyHostile(UrlInfo u) {
    if (isTrusted(u)) return false;
    if (u.isApk) return true;
    if (u.isIpLiteral) return true;
    if (hostileTlds.contains(u.tld)) return true;
    // Brand name inside a non-official domain.
    if (brandLookalike(u) != null) return true;
    // Deep nesting is used to push the real domain off the end of the
    // visible address bar: icici-bank.in.verify-user.xyz
    if (u.subdomainDepth >= 2 && _containsAnyBrand(u.host)) return true;
    return false;
  }

  /// The brand a domain is pretending to be, if any.
  static String? brandLookalike(UrlInfo u) {
    if (isTrusted(u)) return null;
    final haystack = u.host.replaceAll(RegExp(r'[^a-z0-9]'), '');
    for (final entry in brandDomainTokens.entries) {
      final brand = entry.key;
      if (!haystack.contains(brand)) continue;
      // The brand appears — is this one of its official domains?
      final official = entry.value;
      final ok = official.any(
        (d) => u.registrable == d || u.host == d || u.host.endsWith('.$d'),
      );
      if (!ok) return brand;
    }
    return null;
  }

  static bool _containsAnyBrand(String host) {
    final h = host.replaceAll(RegExp(r'[^a-z0-9]'), '');
    return brandDomainTokens.keys.any(h.contains);
  }

  /// A weak-TLD domain is suspicious but not damning.
  static bool isWeakTld(UrlInfo u) =>
      !isTrusted(u) && weakTlds.contains(u.tld);
}
