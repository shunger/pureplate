import 'dart:convert';

/// One course of an event menu and how many dishes it gets.
class EventCourse {
  final String course;
  final int count;

  const EventCourse(this.course, [this.count = 1]);

  Map<String, dynamic> toJson() => {'course': course, 'count': count};

  @override
  bool operator ==(Object other) =>
      other is EventCourse && other.course == course && other.count == count;

  @override
  int get hashCode => Object.hash(course, count);
}

/// What the host asked for when planning an event, plus the prep timeline
/// the AI returned. Stored as JSON on the event's plan.
class EventDetails {
  final String occasion;
  final String theme;
  final int adults;
  final int kids;
  final List<EventCourse> courses;

  /// 'budget', 'moderate' or 'splurge'.
  final String budget;
  final bool makeAhead;
  final bool kidFriendly;
  final String notes;

  /// "2 days before: make the dessert", … in order.
  final List<String> prepTimeline;

  /// Make-ahead notes by recipe id.
  final Map<String, String> makeAheadNotes;

  const EventDetails({
    required this.occasion,
    this.theme = '',
    this.adults = 2,
    this.kids = 0,
    this.courses = const [],
    this.budget = 'moderate',
    this.makeAhead = false,
    this.kidFriendly = false,
    this.notes = '',
    this.prepTimeline = const [],
    this.makeAheadNotes = const {},
  });

  int get guests => adults + kids;
  int get dishCount => courses.fold(0, (sum, c) => sum + c.count);

  EventDetails copyWith({
    List<String>? prepTimeline,
    Map<String, String>? makeAheadNotes,
  }) => EventDetails(
    occasion: occasion,
    theme: theme,
    adults: adults,
    kids: kids,
    courses: courses,
    budget: budget,
    makeAhead: makeAhead,
    kidFriendly: kidFriendly,
    notes: notes,
    prepTimeline: prepTimeline ?? this.prepTimeline,
    makeAheadNotes: makeAheadNotes ?? this.makeAheadNotes,
  );

  /// The `event` field of a generatePlan request.
  Map<String, dynamic> toRequest(String dateLabel) => {
    'occasion': occasion,
    'dateLabel': dateLabel,
    'theme': theme,
    'adults': adults,
    'kids': kids,
    'courses': [for (final c in courses) c.toJson()],
    'budget': budget,
    'makeAhead': makeAhead,
    'kidFriendly': kidFriendly,
    'notes': notes,
  };

  String toJsonString() => jsonEncode({
    ...toRequest(''),
    'prepTimeline': prepTimeline,
    'makeAheadNotes': makeAheadNotes,
  });

  static EventDetails? tryParse(String? json) {
    if (json == null || json.isEmpty) return null;
    try {
      final m = jsonDecode(json) as Map<String, dynamic>;
      int number(Object? v, int fallback) => v is num ? v.toInt() : fallback;
      return EventDetails(
        occasion: m['occasion'] as String? ?? '',
        theme: m['theme'] as String? ?? '',
        adults: number(m['adults'], 2),
        kids: number(m['kids'], 0),
        courses: [
          for (final c in (m['courses'] as List? ?? const []))
            if (c is Map && c['course'] is String)
              EventCourse(c['course'] as String, number(c['count'], 1)),
        ],
        budget: m['budget'] as String? ?? 'moderate',
        makeAhead: m['makeAhead'] == true,
        kidFriendly: m['kidFriendly'] == true,
        notes: m['notes'] as String? ?? '',
        prepTimeline: [
          for (final s in (m['prepTimeline'] as List? ?? const []))
            if (s is String) s,
        ],
        makeAheadNotes: {
          for (final e in ((m['makeAheadNotes'] as Map?) ?? const {}).entries)
            if (e.value is String) e.key.toString(): e.value as String,
        },
      );
    } catch (_) {
      return null;
    }
  }
}
