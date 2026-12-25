import { AgentError } from './errors.js';

export const MAX_AGENT_IMAGE_BYTES = 25 * 1024 * 1024;

export async function readAgentImage(hub, key, id, signal) {
  const tooLarge = () => new AgentError('too-large', `the image is over ${MAX_AGENT_IMAGE_BYTES} bytes`);
  try {
    const ref = await hub.image(key, id);
    if (ref.bytes > MAX_AGENT_IMAGE_BYTES) throw tooLarge();
    const bytes = await ref.read(signal);
    if (!bytes?.length) throw new AgentError('not-found', 'Image not found');
    if (bytes.byteLength > MAX_AGENT_IMAGE_BYTES) throw tooLarge();
    return { ref, bytes };
  } catch (error) {
    if (error.code === 'ENOENT' || error.code === 'session-deleted') throw new AgentError('not-found', 'Image not found');
    throw error;
  }
}
