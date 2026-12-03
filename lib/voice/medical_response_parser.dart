/// Medical Response Parser — AI Doctor Mode
///
/// Parses structured 5-section AI doctor responses into a typed model.
/// Handles both labeled format ("Condition: ...") and plain-text fallback.
///
/// Used by the AI Doctor Screen to display a rich, formatted medical card.
///
/// Safety: Never throws. Returns best-effort parse.
class MedicalResponseParser {
  MedicalResponseParser._();

  // ══════════════════════════════════════════════════════
  //  PUBLIC API
  // ══════════════════════════════════════════════════════

  /// Parse an AI doctor response into a [MedicalResponse].
  ///
  /// Returns null if the response is clearly not a medical response
  /// (e.g., it's a JSON action or a very short system reply).
  static MedicalResponse? parse(String text) {
    if (text.trim().isEmpty) return null;
    if (text.trim().startsWith('{')) return null; // JSON action — skip
    if (text.trim().length < 30) return null; // Too short to be a medical response

    // Try structured format first (labeled sections)
    final structured = _parseStructured(text);
    if (structured != null) return structured;

    // Try heuristic plain-text parse
    return _parsePlainText(text);
  }

  /// Strip all medical section labels from text for clean TTS speech.
  ///
  /// Converts:
  ///   "Condition: viral infection. Explanation: ..."
  /// to:
  ///   "Viral infection. ..."
  static String stripLabelsForTts(String text) {
    var result = text;
    for (final label in _allSectionLabels) {
      result = result.replaceAll(RegExp('$label\\s*', caseSensitive: false), '');
    }
    // Clean up any resulting double spaces or leading newlines
    result = result.replaceAll(RegExp(r'\n{2,}'), '\n');
    result = result.replaceAll(RegExp(r' {2,}'), ' ');
    return result.trim();
  }

  // ══════════════════════════════════════════════════════
  //  SECTION LABEL PATTERNS
  // ══════════════════════════════════════════════════════

  // English labels
  static const _labelCondition = r'Condition\s*:';
  static const _labelExplanation = r'Explanation\s*:';
  static const _labelSymptoms = r'Symptoms?\s*:';
  static const _labelCare = r'Care\s*:';
  static const _labelDoctorWarning = r'Doctor\s*Warning\s*:';

  // Hindi labels (transliterated)
  static const _labelStheeti = r'Stheeti\s*:';
  static const _labelSamasyaSambhavit = r'(Sambhavit\s*)?Sthiti\s*:';
  static const _labelDekhabahal = r'Dekhbhal\s*:';

  static const _allSectionLabels = [
    _labelCondition,
    _labelExplanation,
    _labelSymptoms,
    _labelCare,
    _labelDoctorWarning,
    _labelStheeti,
    _labelSamasyaSambhavit,
    _labelDekhabahal,
  ];

  // ══════════════════════════════════════════════════════
  //  STRUCTURED PARSE — for labeled format
  // ══════════════════════════════════════════════════════

  static MedicalResponse? _parseStructured(String text) {
    final conditionMatch = _extractSection(text, _labelCondition);
    final explanationMatch = _extractSection(text, _labelExplanation);
    final symptomsMatch = _extractSection(text, _labelSymptoms);
    final careMatch = _extractSection(text, _labelCare);
    final doctorWarningMatch = _extractSection(text, _labelDoctorWarning);

    // Need at least condition + one other section to qualify as structured
    if (conditionMatch == null && explanationMatch == null) return null;

    final symptoms = symptomsMatch != null ? _parseBulletList(symptomsMatch) : <String>[];
    final isEmergency = _isEmergencyResponse(doctorWarningMatch ?? text);

    return MedicalResponse(
      condition: conditionMatch ?? '',
      explanation: explanationMatch ?? '',
      symptoms: symptoms,
      care: careMatch ?? '',
      doctorWarning: doctorWarningMatch ?? '',
      rawText: text,
      isEmergency: isEmergency,
    );
  }

  /// Extract text that follows a section label until the next label or end.
  static String? _extractSection(String text, String labelPattern) {
    // Build all-labels alternation for "stop-at" boundary
    const allLabels =
        r'(?:Condition|Explanation|Symptoms?|Care|Doctor\s*Warning)';

    final pattern = RegExp(
      '$labelPattern'
      r'\s*'           // optional whitespace after colon
      r'([\s\S]+?)'    // lazy capture — stop at...
      r'(?='           // lookahead for next label OR end
        '$allLabels'
        r'\s*:|$)',
      caseSensitive: false,
    );

    final match = pattern.firstMatch(text);
    if (match == null) return null;

    final extracted = match.group(1)?.trim();
    if (extracted == null || extracted.isEmpty) return null;
    return extracted;
  }

  // ══════════════════════════════════════════════════════
  //  PLAIN TEXT PARSE — heuristic fallback
  // ══════════════════════════════════════════════════════

  static MedicalResponse? _parsePlainText(String text) {
    // Check if this looks like a medical response at all
    if (!_looksLikeMedicalResponse(text)) return null;

    final isEmergency = _isEmergencyResponse(text);
    final isHindi = RegExp(r'[\u0900-\u097F]').hasMatch(text);

    // Split into sentences and cleanly separate compound "medicine..., but consult a doctor..." sentences
    final rawSentences = text
        .split(RegExp(r'(?<=[.।!?])\s+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    if (rawSentences.isEmpty) return null;

    final explanationParts = <String>[];
    final warningParts = <String>[];

    for (final sentence in rawSentences) {
      final split = _splitDoctorWarningClause(sentence);
      if (split.warning.isNotEmpty) {
        warningParts.add(split.warning);
      }
      if (split.main.isNotEmpty && !_isPureEmpathySentence(split.main)) {
        explanationParts.add(split.main);
      }
    }

    // 1. POSSIBLE CONDITION: extract only the actual condition(s), never empathy/warnings
    var condition = _extractConditionLabel(text, isHindi: isHindi);
    if (condition.isEmpty && explanationParts.isNotEmpty) {
      condition = explanationParts.first;
    }

    // 2. EXPLANATION: probable cause, guidance, and context (excluding pure empathy opener & doctor warning)
    var explanation = explanationParts.join(' ').trim();
    if (explanation.isEmpty) {
      explanation = rawSentences
          .map((s) => _splitDoctorWarningClause(s).main)
          .where((s) => s.isNotEmpty)
          .join(' ')
          .trim();
    }

    // 3. DOCTOR WARNING: strictly the doctor consultation / prescription / urgent-care warning
    var doctorWarning = warningParts.join(' ').trim();
    if (doctorWarning.isEmpty && isEmergency) {
      doctorWarning = rawSentences.last;
    }

    return MedicalResponse(
      condition: condition,
      explanation: explanation,
      symptoms: [],
      care: '',
      doctorWarning: doctorWarning,
      rawText: text,
      isEmergency: isEmergency,
    );
  }

  // ══════════════════════════════════════════════════════
  //  HELPERS
  // ══════════════════════════════════════════════════════

  static bool _isPureEmpathySentence(String sentence) {
    final s = sentence.toLowerCase();
    final hasEmpathy = s.contains('सुनकर') ||
        s.contains('बुरा लगा') ||
        s.contains('परेशान होंगे') ||
        s.contains('चिंता न करें') ||
        s.contains('घबराइए मत') ||
        s.contains("sorry to hear") ||
        s.contains("don't worry") ||
        s.contains('i understand how uncomfortable');
    if (!hasEmpathy) return false;
    // If it also mentions a cause, medicine, rupee price, or question, keep it as explanation
    final hasSubstantiveInfo = s.contains('वजह') ||
        s.contains('कारण') ||
        s.contains('रुपये') ||
        s.contains('rupees') ||
        s.contains('mg') ||
        s.contains('tablet') ||
        s.contains('?') ||
        s.contains('because') ||
        s.contains('due to');
    return !hasSubstantiveInfo;
  }

  static ({String main, String warning}) _splitDoctorWarningClause(String sentence) {
    // Check if there is an inline transition like ", लेकिन लेने से पहले किसी Doctor से..."
    final transitionPatterns = [
      RegExp(
        r'[,;]?\s*(?:लेकिन|परंतु|पर|मगर)\s+((?:लेने से पहले|कृपया|हमेशा|किसी\s+)?(?:[^.।!?]*(?:doctor|डॉक्टर|चिकित्सक|hospital|अस्पताल|112))[^.।!?]*[.।!?]?)$',
        caseSensitive: false,
      ),
      RegExp(
        r'[,;]?\s*(?:(?:but|however|and)\s+)?((?:please\s+|always\s+)(?:before\s+taking[^.!?]*\s+)?(?:consult|verify|check|ask|see|visit|get\s+it\s+prescribed)[^.!?]*(?:doctor|physician|clinician|hospital|112)[^.!?]*[.!?]?)$',
        caseSensitive: false,
      ),
      RegExp(
        r'[,;]?\s*(?:but|however)\s+((?:consult|verify|check|ask|see|visit|get\s+it\s+prescribed)[^.!?]*(?:doctor|physician|clinician|hospital|112)[^.!?]*[.!?]?)$',
        caseSensitive: false,
      ),
    ];

    for (final pattern in transitionPatterns) {
      final match = pattern.firstMatch(sentence);
      if (match != null) {
        final warning = match.group(1)!.trim();
        var main = sentence.substring(0, match.start).trim();
        main = main.replaceAll(RegExp(r'[,;\s]+$'), '');
        if (main.isNotEmpty && !RegExp(r'[.।!?]$').hasMatch(main)) {
          main = '$main${RegExp(r'[\u0900-\u097F]').hasMatch(main) ? '।' : '.'}';
        }
        return (main: main, warning: warning);
      }
    }

    // Whole sentence is a doctor / emergency warning
    final s = sentence.toLowerCase();
    final isWarningSentence = s.contains('doctor') ||
        s.contains('डॉक्टर') ||
        s.contains('चिकित्सक') ||
        s.contains('hospital') ||
        s.contains('अस्पताल') ||
        s.contains('112') ||
        s.contains('milein') ||
        s.contains('dekhayein') ||
        s.contains('consult') ||
        s.contains('prescribe') ||
        s.contains('emergency');

    if (isWarningSentence) {
      return (main: '', warning: sentence.trim());
    }
    return (main: sentence.trim(), warning: '');
  }

  static String _extractConditionLabel(String text, {required bool isHindi}) {
    final lower = text.toLowerCase();
    final matches = <String>[];

    const conditionMap = <List<String>>[
      // [keywords..., hindiLabel, englishLabel]
      ['सीने में दर्द|chest pain', 'सीने में दर्द (Chest Pain)', 'Chest Pain'],
      ['सांस फूल|सांस लेने|breathing|breathless', 'सांस की तकलीफ़', 'Breathing Difficulty'],
      ['चक्कर|vertigo|dizz', 'चक्कर / वर्टिगो (Vertigo)', 'Vertigo / Dizziness'],
      ['वायरल इन्फेक्शन|viral infection', 'वायरल इन्फेक्शन', 'Viral Infection'],
      ['एसिडिटी|अम्लता|acid reflux|acidity|heartburn', 'एसिडिटी / गैस (Acidity)', 'Acidity / Acid Reflux'],
      ['माइग्रेन|migraine', 'माइग्रेन (Migraine)', 'Migraine'],
      ['सिर दर्द|सिरदर्द|sar dard|sir dard|headache', 'सिर दर्द', 'Headache'],
      ['तेज़ बुखार|बुखार|bukhar|fever', 'बुखार (Fever)', 'Fever'],
      ['खांसी|cough|गले में खराश|sore throat', 'खांसी / गले की खराश', 'Cough / Sore Throat'],
      ['जुकाम|सर्दी|running nose|runny nose|cold|allergy|एलर्जी', 'सर्दी-जुकाम / एलर्जी', 'Cold / Allergic Rhinitis'],
      ['उल्टी|मतली|nausea|vomit', 'उल्टी / मतली', 'Nausea / Vomiting'],
      ['दस्त|loose motion|diarrhea', 'दस्त (Diarrhea)', 'Diarrhea'],
      ['कब्ज|constipat', 'कब्ज़ (Constipation)', 'Constipation'],
      ['पानी की कमी|dehydration', 'डिहाइड्रेशन (पानी की कमी)', 'Dehydration'],
      ['पेट दर्द|पेट में दर्द|stomach|gastric|गैस', 'पेट की परेशानी / गैस', 'Gastric Discomfort'],
      ['जोड़ों में दर्द|joint pain|body ache|बदन दर्द|सूजन|swelling', 'शरीर / जोड़ों में दर्द', 'Body / Joint Pain'],
      ['ब्लड प्रेशर|blood pressure|hypertension', 'ब्लड प्रेशर', 'Blood Pressure'],
      ['डायबिटीज|शुगर|diabetes|blood sugar', 'ब्लड शुगर / डायबिटीज', 'Blood Sugar / Diabetes'],
    ];

    for (final entry in conditionMap) {
      final regex = RegExp(entry[0], caseSensitive: false);
      if (regex.hasMatch(lower)) {
        final label = isHindi ? entry[1] : entry[2];
        if (!matches.contains(label)) matches.add(label);
        if (matches.length >= 2) break;
      }
    }

    return matches.join(' / ');
  }

  static bool _looksLikeMedicalResponse(String text) {
    final lower = text.toLowerCase();
    const medicalKeywords = [
      'lagta hai', 'could be', 'symptoms', 'lakshan', 'dawai', 'doctor',
      'paracetamol', 'pantoprazole', 'naxdom', 'pan-d', 'cetirizine',
      'rest', 'relief', 'infection', 'viral', 'chest', 'acidity', 'vertigo',
      'bukhaar', 'khansi', 'dard', 'pain', 'fever', 'cough', 'blood',
      'aaram', 'doctor se milein', 'hospital', 'emergency', 'seek', 'rupees',
      'डॉक्टर', 'बुखार', 'एसिडिटी', 'इन्फेक्शन', 'दवा', 'दवाई', 'रुपये',
      'चक्कर', 'खांसी', 'जुकाम', 'दर्द', 'कमजोरी', 'कब्ज', 'अस्पताल', 'गोली',
    ];
    return medicalKeywords.any((kw) => lower.contains(kw));
  }

  static bool _isEmergencyResponse(String text) {
    final lower = text.toLowerCase();
    const emergencyKeywords = [
      'turant', 'abhi', 'immediately', 'emergency', 'ambulance', '112',
      'heart attack', 'stroke', 'bleeding', 'unconscious', 'hospital',
      'sos', 'critical', 'serious', 'urgent', 'chest pain',
      'तुरंत', 'आपातकाल', 'अस्पताल', 'सीने में दर्द', 'एम्बुलेंस',
    ];
    return emergencyKeywords.any((kw) => lower.contains(kw));
  }

  /// Parse a text block into a bullet list.
  /// Handles: "- item", "• item", "* item", or comma/newline-separated items.
  static List<String> _parseBulletList(String text) {
    final lines = text.split(RegExp(r'\n|•|-|\*'));
    final results = <String>[];

    for (final line in lines) {
      final trimmed = line.replaceAll(RegExp(r'^[\s\-•*]+'), '').trim();
      if (trimmed.isNotEmpty && trimmed.length > 2) {
        results.add(trimmed);
      }
    }

    // If no bullets found, treat comma-separated as list items (for Hindi responses)
    if (results.isEmpty) {
      final commaItems = text.split(RegExp(r',\s*'));
      for (final item in commaItems) {
        final trimmed = item.trim();
        if (trimmed.isNotEmpty && trimmed.length > 2) {
          results.add(trimmed);
        }
      }
    }

    return results;
  }
}

// ══════════════════════════════════════════════════════
//  MEDICAL RESPONSE MODEL
// ══════════════════════════════════════════════════════

/// Typed model for a structured AI doctor medical response.
///
/// All fields may be empty if the AI did not include that section.
/// Use [isEmergency] to decide if the Doctor Warning should be shown prominently.
class MedicalResponse {
  /// Short description of the possible condition (non-final).
  final String condition;

  /// 1–2 line explanation of what is happening.
  final String explanation;

  /// Common matching symptoms (as a list for chip display).
  final List<String> symptoms;

  /// Basic safe remedies (home / OTC).
  final String care;

  /// When to see a doctor — shown prominently if [isEmergency].
  final String doctorWarning;

  /// Full raw AI text — used for TTS.
  final String rawText;

  /// Whether this response indicates an urgent/emergency situation.
  final bool isEmergency;

  const MedicalResponse({
    required this.condition,
    required this.explanation,
    required this.symptoms,
    required this.care,
    required this.doctorWarning,
    required this.rawText,
    this.isEmergency = false,
  });

  /// True if this response has at least one non-empty section to display.
  bool get hasContent =>
      condition.isNotEmpty ||
      explanation.isNotEmpty ||
      symptoms.isNotEmpty ||
      care.isNotEmpty ||
      doctorWarning.isNotEmpty;
}
