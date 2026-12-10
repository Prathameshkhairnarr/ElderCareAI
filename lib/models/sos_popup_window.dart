import '../models/alert_model.dart';

class SosPopupWindow {
  static const lifetime = Duration(minutes: 2);
  final Map<int, DateTime> firstSeen;
  SosPopupWindow([Map<int, DateTime>? saved]) : firstSeen = saved ?? {};
  static bool isSos(AlertModel a) =>
      a.type.toLowerCase().contains('sos') ||
      a.type.toLowerCase().contains('emergency');
  void observe(List<AlertModel> alerts, DateTime now) {
    for (final a in alerts) {
      final age = now.difference(a.createdAt);
      if (isSos(a) && !a.isRead && !age.isNegative && age < lifetime)
        firstSeen.putIfAbsent(a.id, () => now);
    }
  }

  List<AlertModel> visible(List<AlertModel> alerts, DateTime now) => alerts
      .where(
        (a) =>
            isSos(a) &&
            !a.isRead &&
            firstSeen.containsKey(a.id) &&
            now.isBefore(firstSeen[a.id]!.add(lifetime)),
      )
      .toList();
}
