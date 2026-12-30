export const defaultKeys = {
  'ctrl+k': 'switch',
  'ctrl+x': 'new',
  'ctrl+o': 'open',
  'ctrl+r': 'resume',
  'alt+a': 'agent',
  'ctrl+y': 'answer',
  'ctrl+t': 'tools',
};

const shortcuts = [
  ['Area', 'Keys', 'Action'],
  ['Panels', 'F2 / F3', 'Agents and sessions / details'],
  ['', 'F1', 'Read conversation'],
  ['', 'Tab / Shift+Tab', 'Next / previous panel'],
  ['', 'Enter / l', 'Select / open options'],
  ['', 'Ctrl+O', 'Open in tmux'],
  ['', 'Enter / l on host', 'Switch host / manage hosts'],
  ['', 's in F2', 'Sort sessions by name / time'],
  ['Menus', 'j / k', 'Down / up'],
  ['', 'Ctrl+N / Ctrl+P', 'Next / previous'],
  ['', 'Enter or l', 'Open'],
  ['', 'Esc or h', 'Back'],
  ['', '/', 'Filter'],
  ['Views', 'g / G', 'First / last line'],
  ['Prompt', 'Enter', 'Send or steer'],
  ['', 'Ctrl+L', 'Complete command or skill'],
  ['', 'Ctrl+S', 'Queue next turn'],
  ['', 'Shift+Enter or Ctrl+J', 'Insert newline'],
  ['', 'Ctrl+B / Ctrl+F', 'Back / forward one character'],
  ['', 'Alt+B / Alt+F', 'Back / forward one word'],
  ['', 'Ctrl+A / Ctrl+E', 'Line start / end'],
  ['', 'Ctrl+G', 'Open editor'],
  ['', 'Ctrl+V', 'Paste clipboard image or text'],
  ['', '↑ / ↓', 'Browse session prompts from an empty input'],
  ['', '$', 'Reference a skill'],
  ['', '@ / !', 'Reference a file / run shell command'],
  ['', 'Esc', 'Go back or confirm interruption'],
  ['Reading', 'j / k', 'Down / up one line'],
  ['', 'b / f', 'Previous / next page'],
  ['', 'u / d', 'Up / down half a page'],
  ['', '[ / ]', 'Previous / next user prompt'],
  ['', '{ / }', 'Previous / next code block'],
  ['', 'y', 'Copy selected code or the only visible block in this reply'],
  ['', 'Enter', 'Prompt actions and fork after the reply'],
  ['', 'Shift+C', 'Copy the prompt with images'],
  ['', 'i', 'View prompt images · c copies the current image'],
  ['', 'c', 'Copy the reply to this prompt'],
  ['', 'm', 'Preview code blocks, images, GIFs, videos, SVG, Mermaid and formulas'],
  ['', 'g / G', 'First / last line'],
  ['', 'Ctrl+T', 'Toggle tools, thinking and completed todos'],
  ['', 'Shift+drag', 'Select text'],
  ['', 'q, Esc or F1', 'Return to prompt'],
  ['Preview', 'y / Y', 'Copy original / current frame · PNG for SVG, Mermaid and formulas'],
  ['', 'c / s', 'Copy path or source / toggle source'],
  ['', 'n / p · q / m', 'Next / previous · return to reading'],
  ['Tables', 'h/j/k/l · H/L', 'Move by cell · previous / next columns'],
  ['', 'Enter · w', 'Open or close field · switch wrap mode'],
  ['', 'y / c', 'Copy field / original code block'],
];

export function help(commands, keys = defaultKeys) {
  const bindings = Object.entries(keys);
  const rows = Object.entries(commands).map(([name, label]) => {
    const shortcuts = bindings.filter(([key, cmd]) => key !== 'ctrl+a' && cmd === name)
      .map(([key]) => (key.startsWith('alt+') ? 'Alt+' : 'Ctrl+') + key.at(-1).toUpperCase());
    if (name === 'sessions') shortcuts.push('F2');
    if (name === 'details') shortcuts.push('F3');
    return [`/${name}`, shortcuts.join(', '), label.split(' · ')[0]];
  });
  return [shortcuts, [['Command', 'Shortcut', 'Action'], ...rows]];
}
