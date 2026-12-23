abstract final class UiSchema {
  static const version = 1;

  static const maxBytes = 64 * 1024;

  static const maxDepth = 32;

  static const topKeys = [
    'version',
    'header',
    'composer',
    'emptyState',
    'drawer',
    'density',
    'hide',
    'theme',
    'pet',
    'shortcuts',
    'plugins',
  ];


  static const headerBuiltins = ['newChat', 'detail', 'schedule', 'agents', 'model'];
  static const headerCustomMax = 3;
  static const headerLabelMax = 8;


  static const quickActionsMax = 8;
  static const quickLabelMax = 10;
  static const suggestionsMax = 6;
  static const suggestionTitleMax = 20;
  static const suggestionSubtitleMax = 40;


  static const drawerGroups = ['pinned', 'folders', 'today', 'yesterday', 'thisWeek', 'earlier'];

  static const drawerSorts = ['activity', 'created'];

  static const drawerFilters = ['all', 'running', 'pending', 'unread'];
  static const densities = ['compact', 'comfortable'];

  static const hideItems = [
    'turnFooter',
    'tokenCount',
    'reasoningDetails',
    'activityStrip',
    'whaleTail',
    'todoPill',
    'goalBar',
    'pluginCapsule',
  ];
  static const themeModes = ['system', 'light', 'dark'];

  static const accentPresets = ['mist', 'daiqing', 'dusk', 'turquoise', 'amber', 'graphite'];
  static const petPositions = ['top-left', 'top-right', 'bottom-left', 'bottom-right'];


  static const shortcutsMax = 20;

  static const shortcutKeys = [
    'a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j', 'k', 'l', 'm',
    'n', 'o', 'p', 'q', 'r', 's', 't', 'u', 'v', 'w', 'x', 'y', 'z',
    '0', '1', '2', '3', '4', '5', '6', '7', '8', '9',
    'f1', 'f2', 'f3', 'f4', 'f5', 'f6', 'f7', 'f8', 'f9', 'f10', 'f11', 'f12',
    '/', ',', '.', '[', ']', 'enter', 'up', 'down', 'left', 'right',
  ];

  static const systemModifiers = ['meta', 'cmd', 'command', 'win', 'super', 'os'];

  static const reservedShortcuts = [
    'ctrl+a',
    'ctrl+c',
    'ctrl+v',
    'ctrl+x',
    'ctrl+y',
    'ctrl+z',
    'ctrl+shift+v',
    'ctrl+shift+z',
    'alt+f4',
  ];


  static const seatModes = ['native', 'island', 'web', 'hidden'];


  static const actionTypes = ['send', 'open', 'command', 'link'];
  static const sendTextMax = 2000;
  static const commandArgsMax = 500;
  static const urlMax = 2000;

  static const pages = [
    'session-detail',
    'artifacts',
    'files',
    'terminal',
    'export',
    'jobs',
    'plan-goal',
    'skills',
    'subagents',
    'reference',
    'schedules',
    'permission',
    'agent-presets',
    'models',
    'subagent-settings',
    'agent-loop',
    'shell-settings',
    'web-search',
    'plugins',
    'plugin-inventory',
    'cordis',
    'agent-team',
    'cot-translation',
    'voice-input',
    'forum',
    'community',
    'ds-bot',
    'share-profile',
    'search',
    'notifications',
    'workspaces',
    'general',
    'account',
    'remote',
    'phone',
    'system-actions',
    'engine',
    'diagnostics',
    'web',
    'new-chat',
    'settings',
  ];

  static const icons = [
    'bolt',
    'star',
    'sparkle',
    'heart',
    'flag',
    'bookmark',
    'pin',
    'bell',
    'clock',
    'alarm',
    'calendar',
    'todo',
    'note',
    'document',
    'folder',
    'search',
    'code',
    'terminal',
    'globe',
    'chart',
    'lightbulb',
    'book',
    'puzzle',
    'robot',
    'chat',
    'mail',
    'translate',
    'image',
    'camera',
    'mic',
    'link',
    'summary',
    'wrench',
    'bug',
    'travel',
    'school',
    'home',
    'play',
    'refresh',
    'archive',
    'team',
    'wallet',
    'palette',
  ];
}
