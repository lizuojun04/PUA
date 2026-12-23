library;

import 'models.dart';

List<TodoItem>? foldTodos(SessionProjections projections, Iterable<SessionLogEvent> events) {
  final seeded = projections.has('todos');
  var current = seeded ? projections.todos : null;
  final after = seeded ? projections.asOfSeq : -1;
  for (final event in events) {
    if (event.seq <= after) continue;
    switch (event) {
      case TodoWriteEvent(:final todos):
        current = todos;
      case TurnStartedEvent():
        current = null;
      default:
        break;
    }
  }
  return current;
}
