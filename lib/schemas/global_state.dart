part of axis_dashboard;

class GlobalState extends JSONSerialisable {
  final List<TermData> terms;
  final int currentTermNum;

  const GlobalState({
    required this.terms,
    required this.currentTermNum,
  });

  int currentTermIndexAt(DateTime instant) {
    final index = terms.indexWhere((term) => term.containsDay(instant));
    return index < 0 ? currentTermNum : index;
  }

  int get effectiveCurrentTermNum => currentTermIndexAt(DateTime.now());

  GlobalState.fromJson(JSON json)
    : currentTermNum = json['currentTermNum'] as int,
      terms = (json['terms'] as List)
          .cast<JSON>()
          .map(
            (m) => TermData.fromJson(m),
          )
          .toList();

  @override
  JSON toJson() => {
    'terms': terms.map((t) => t.toJson()).toList(),
    'currentTermNum': currentTermNum,
  };
}
