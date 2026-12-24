const runtime = require('../tools/harness-runtime.cjs');
const { load } = runtime;
const example = load('harness', ['example/AgentExample','example/IndependentHost','example/MeetingExample','example/RdbTodoRepository'], 'runAgentExample, runIndependentHost, runMeetingExample, TodoPlugin, RdbTodoRepository', { ...runtime });

module.exports = { ...runtime, ...example };
