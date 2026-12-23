const _open = '<dsh-note>';
final _notes = RegExp(r'<dsh-note>[\s\S]*?</dsh-note>\n?');
final _leading = RegExp(r'^(?:<dsh-note>[\s\S]*?</dsh-note>\n?)+');

String appNote(String note) => '$_open${note.replaceAll('</dsh-note>', r'<\/dsh-note>')}</dsh-note>';

String withoutAppNotes(String text) => text.contains(_open) ? text.replaceAll(_notes, '') : text;

String withAppNotesOf(String original, String edited) => '${_leading.firstMatch(original)?[0] ?? ''}$edited';
