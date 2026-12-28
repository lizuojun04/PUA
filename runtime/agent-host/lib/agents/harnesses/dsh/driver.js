
export function sync({ dataRoot, backendId, channel, cleanChannelHome }) {
  if (!channel) cleanChannelHome(dataRoot, backendId);
}
export const environment = ({ extra, effectiveKey }) => ({ ...extra, PUA_DSH_API_KEY: effectiveKey });
