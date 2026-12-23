export function workerEnvironment(env) {
  const clean = { ...env };
  delete clean.NODE_OPTIONS;
  delete clean.NODE_PATH;
  return clean;
}
