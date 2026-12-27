// Each query forks the main conversation read-only. Carry prior side turns only
// in this live session, never in the main prompt or a client-side conversation.
export function sideConversation(query) {
  const turns = [];
  const transcript = () => turns.join('\n\n');
  return {
    name: 'side', aliases: ['btw'], description: 'Ask in a separate side conversation',
    argumentHint: '<question>',
    async execute(question, signal) {
      if (!question) return transcript() || 'Use /side <question> to ask without changing the main conversation.';
      const prompt = turns.length ? 'Continue this side conversation.\n' + transcript() + '\n\n' + question : question;
      const { answer, error } = await query.ask(prompt, { signal });
      if (!answer) throw Error(error || 'No response to the side question.');
      const turn = '> ' + question.replaceAll('\n', '\n> ') + '\n\n' + answer;
      if (!signal.aborted) turns.push(turn);
      return turn;
    },
  };
}
