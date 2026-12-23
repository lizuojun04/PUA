final _ansi = RegExp(r'\x1B\[[0-9;?]*[ -/]*[@-~]');

String stripAnsi(String line) => line.replaceAll(_ansi, '');
