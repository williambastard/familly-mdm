/// Days always run from Monday to Sunday. The relay uses the family's
/// calendar day, including when a device is travelling.
class ChildPlan {
  ChildPlan({
    required List<int> school,
    required List<int> holiday,
    this.mode = 'school',
    this.from,
    this.until,
  }) : school = List.unmodifiable(school),
       holiday = List.unmodifiable(holiday) {
    for (final week in [school, holiday]) {
      if (week.length != 7 || week.any((v) => v < 0 || v > 1440)) {
        throw const FormatException('Semaine invalide.');
      }
    }
    if (!const {'school', 'holiday', 'dates'}.contains(mode) ||
        (mode == 'dates'
            ? from == null || until == null || from!.isAfter(until!)
            : from != null || until != null)) {
      throw const FormatException('Période invalide.');
    }
  }

  factory ChildPlan.standard([int minutes = 30]) => ChildPlan(
    school: List.filled(7, minutes),
    holiday: List.filled(7, minutes),
  );

  factory ChildPlan.read(Map<String, dynamic> data) {
    DateTime? date(String? value) {
      if (value == null) return null;
      final day = DateTime.parse(value);
      if (_iso(day) != value) throw const FormatException();
      return day;
    }

    return ChildPlan(
      school: List<int>.from(data['school']),
      holiday: List<int>.from(data['holiday']),
      mode: data['mode'],
      from: date(data['from']),
      until: date(data['until']),
    );
  }

  final List<int> school;
  final List<int> holiday;
  final String mode;
  final DateTime? from;
  final DateTime? until;

  static String _iso(DateTime day) => day.toIso8601String().split('T').first;

  bool onHoliday(DateTime date) =>
      mode == 'holiday' ||
      mode == 'dates' &&
          _iso(date).compareTo(_iso(from!)) >= 0 &&
          _iso(date).compareTo(_iso(until!)) <= 0;

  int minutes(DateTime day) =>
      (onHoliday(day) ? holiday : school)[day.weekday - 1];

  Map<String, dynamic> toJson() => {
    'school': school,
    'holiday': holiday,
    'mode': mode,
    if (from != null) 'from': _iso(from!),
    if (until != null) 'until': _iso(until!),
  };
}
