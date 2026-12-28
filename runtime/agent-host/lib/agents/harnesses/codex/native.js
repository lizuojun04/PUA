export async function native({ name, session, root, env }) {
  let args;
  args = ['--remote', 'unix://', ...session ? ['resume', session] : []];
  return { args, env };
}
