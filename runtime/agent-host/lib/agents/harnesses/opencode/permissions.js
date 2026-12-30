const fullAccess = 'full-access';

export function permissionControls({ agentModes, emit, whileIdle }) {
  const roles = () => agentModes()?.list() ?? [];
  if (roles().some(option => option.id === fullAccess)) return;
  let automatic = false;
  const current = () => automatic ? fullAccess : agentModes()?.current() || 'default';
  return {
    modes: {
      current,
      list() {
        const options = roles();
        const active = agentModes()?.current();
        const role = options.find(o => o.id === active);
        return [
          ...(options.length ? options : [{ id: 'default', label: 'Default' }]),
          { id: fullAccess, label: 'Full Access',
            description: 'OpenCode --auto' + (role ? ' · ' + role.label : '') +
              ' · Auto-approve tool requests for this session. Explicit denials still apply.' },
        ];
      },
      async set(id) {
        if (id === current()) return;
        const native = agentModes();
        if (id === fullAccess) {
          await whileIdle(() => {
            automatic = true;
            emit([{ type: 'mode.changed', modeId: fullAccess }]);
          });
          return;
        }
        if (automatic) {
          automatic = false;
          emit([{ type: 'mode.changed', modeId: current() }]);
        }
        if (native && id !== native.current()) await native.set(id);
      },
    },
    // https://github.com/anomalyco/opencode/blob/v1.19.6/packages/opencode/src/cli/cmd/run.ts#L792-L802
    selectPermission({ options }) {
      if (automatic) return options.find(o => o.optionId === 'once' && o.kind === 'allow_once');
    },
  };
}
