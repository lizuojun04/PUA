// The CLI inventory and a single health check have different lifetimes.
// A failed probe must not make a known installation (or its history) vanish.
export function probeHealth(result, previous, policy, root) {
  if (result.stale || result.cliFound === false) return result;
  const transient = result.status === 'degraded' || result.status === 'broken' &&
    (result.timedOut || /^(?:Version check timed out|Detection timed out|(?:spawn \S+ )?(?:ETIMEDOUT|EAGAIN|EMFILE|ENFILE|EBUSY|ETXTBSY))\b/i.test(result.diagnostic));
  if (!transient) return result;
  const same = previous?.installed && (!result.executablePath || result.executablePath === previous.executablePath);
  if (!same && !result.cliFound) return result;
  if (!same && policy.locate?.(root, result, result.version).status === 'needs-component')
    return { ...result, installed: false, status: 'needs-component' };
  return {
    ...(same && previous), ...result,
    installed: true, status: 'degraded',
  };
}
