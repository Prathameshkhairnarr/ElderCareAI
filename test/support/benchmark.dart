/// Shared benchmark harness: runs a detector over the labeled corpus and
/// reports precision / recall / confusion matrix.
library;

import 'sms_corpus.dart';

/// What a detector under test must return for one sample.
class Prediction {
  /// true if the detector would raise a fraud warning to the elder.
  final bool flaggedFraud;

  /// true if the detector would increase the elder's risk score.
  final bool raisesRiskScore;

  /// Free-text detail for the report.
  final String detail;

  const Prediction({
    required this.flaggedFraud,
    required this.raisesRiskScore,
    this.detail = '',
  });
}

typedef Detector = Prediction Function(SmsSample sample);

class BenchmarkResult {
  final String name;
  final int corpusSize;
  final int corpusFraud;
  final int corpusLegit;
  final List<SmsSample> truePositives;
  final List<SmsSample> falsePositives;
  final List<SmsSample> trueNegatives;
  final List<SmsSample> falseNegatives;
  final Map<String, String> details;

  /// Legit samples that wrongly inflated the risk score.
  final List<SmsSample> riskScoreFalsePositives;

  BenchmarkResult({
    required this.name,
    required this.corpusSize,
    required this.corpusFraud,
    required this.corpusLegit,
    required this.truePositives,
    required this.falsePositives,
    required this.trueNegatives,
    required this.falseNegatives,
    required this.details,
    required this.riskScoreFalsePositives,
  });

  int get tp => truePositives.length;
  int get fp => falsePositives.length;
  int get tn => trueNegatives.length;
  int get fn => falseNegatives.length;

  double get precision => tp + fp == 0 ? 1.0 : tp / (tp + fp);
  double get recall => tp + fn == 0 ? 1.0 : tp / (tp + fn);
  double get f1 => precision + recall == 0
      ? 0.0
      : 2 * precision * recall / (precision + recall);

  /// Fraction of legit messages wrongly warned about. The number that
  /// decides whether an elder keeps trusting the app.
  double get falsePositiveRate =>
      fp + tn == 0 ? 0.0 : fp / (fp + tn);

  String report() {
    final b = StringBuffer();
    b.writeln('');
    b.writeln('═══════════════════════════════════════════════════════════');
    b.writeln('  $name');
    b.writeln('═══════════════════════════════════════════════════════════');
    b.writeln('  Corpus: $corpusSize samples '
        '($corpusFraud fraud, $corpusLegit legit)');
    b.writeln('');
    b.writeln('                  predicted FRAUD   predicted LEGIT');
    b.writeln('  actual FRAUD          ${tp.toString().padLeft(3)}  (TP)        '
        '${fn.toString().padLeft(3)}  (FN)');
    b.writeln('  actual LEGIT          ${fp.toString().padLeft(3)}  (FP)        '
        '${tn.toString().padLeft(3)}  (TN)');
    b.writeln('');
    b.writeln('  Precision            ${_pct(precision)}   '
        '(of what it flags, how much is real fraud)');
    b.writeln('  Recall               ${_pct(recall)}   '
        '(of real fraud, how much it catches)');
    b.writeln('  F1                   ${_pct(f1)}');
    b.writeln('  False-positive rate  ${_pct(falsePositiveRate)}   '
        '(legit messages wrongly warned about)');
    b.writeln('  Risk-score FPs       ${riskScoreFalsePositives.length}'
        '/$corpusLegit   '
        '(legit messages that inflated the risk score)');

    if (falsePositives.isNotEmpty) {
      b.writeln('');
      b.writeln('  ── FALSE POSITIVES (legit flagged as fraud) ──');
      for (final s in falsePositives) {
        b.writeln('   ✗ ${s.id.padRight(24)} ${details[s.id] ?? ''}');
        b.writeln('       why legit: ${s.note}');
      }
    }
    if (falseNegatives.isNotEmpty) {
      b.writeln('');
      b.writeln('  ── FALSE NEGATIVES (fraud missed) ──');
      for (final s in falseNegatives) {
        b.writeln('   ✗ ${s.id.padRight(24)} ${details[s.id] ?? ''}');
        b.writeln('       why fraud: ${s.note}');
      }
    }
    if (riskScoreFalsePositives.isNotEmpty) {
      b.writeln('');
      b.writeln('  ── RISK SCORE INFLATED BY LEGIT MESSAGES ──');
      for (final s in riskScoreFalsePositives) {
        b.writeln('   ! ${s.id.padRight(24)} ${details[s.id] ?? ''}');
      }
    }
    b.writeln('');
    return b.toString();
  }

  static String _pct(double v) =>
      '${(v * 100).toStringAsFixed(1).padLeft(5)}%';
}

BenchmarkResult runBenchmark(
  String name,
  Detector detector, {
  List<SmsSample> corpus = allSamples,
}) {
  final tp = <SmsSample>[];
  final fp = <SmsSample>[];
  final tn = <SmsSample>[];
  final fn = <SmsSample>[];
  final riskFp = <SmsSample>[];
  final details = <String, String>{};

  for (final sample in corpus) {
    final p = detector(sample);
    details[sample.id] = p.detail;

    if (sample.truth == Truth.fraud) {
      (p.flaggedFraud ? tp : fn).add(sample);
    } else {
      (p.flaggedFraud ? fp : tn).add(sample);
      if (p.raisesRiskScore) riskFp.add(sample);
    }
  }

  return BenchmarkResult(
    name: name,
    corpusSize: corpus.length,
    corpusFraud: corpus.where((s) => s.truth == Truth.fraud).length,
    corpusLegit: corpus.where((s) => s.truth == Truth.legit).length,
    truePositives: tp,
    falsePositives: fp,
    trueNegatives: tn,
    falseNegatives: fn,
    details: details,
    riskScoreFalsePositives: riskFp,
  );
}
