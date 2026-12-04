// Explicit, per-turn extension for Pi's native tool registry.
export default async function duoEvidence(pi) {
  const url = 'http://127.0.0.1:' + process.env.DUO_AGENT_PORT;
  const headers = { authorization: 'Bearer ' + process.env.DUO_AGENT_TOKEN };
  const catalog = await fetch(url + '/tools', { headers, redirect: 'error' });
  if (!catalog.ok) throw new Error('Duo evidence tools are unavailable.');
  for (const tool of await catalog.json()) {
    pi.registerTool({
      name: tool.name,
      label: tool.name,
      description: tool.description,
      parameters: tool.inputSchema,
      async execute(_id, args, signal) {
        const res = await fetch(url + '/call', {
          method: 'POST', signal, redirect: 'error',
          headers: { ...headers, 'content-type': 'application/json' },
          body: JSON.stringify({ name: tool.name, arguments: args }),
        });
        if (!res.ok) throw new Error('Duo could not complete this tool call.');
        return { content: [{ type: 'text', text: await res.text() }], details: {} };
      },
    });
  }
}
