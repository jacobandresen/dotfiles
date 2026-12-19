// Reporter for util/node_test.lua: one JSON line per finished test, with the source line that defined it.
export default async function* (source) {
  for await (const { type, data } of source) {
    if (type !== 'test:pass' && type !== 'test:fail') continue;
    const error = data.details?.error?.cause ?? data.details?.error;
    yield JSON.stringify({
      name: data.name,
      file: data.file,
      line: data.line,
      status: type === 'test:fail' ? 'failed' : data.skip !== undefined || data.todo !== undefined ? 'skipped' : 'passed',
      ms: data.details?.duration_ms,
      message: type === 'test:fail' ? String(error?.message ?? error) : undefined,
      stack: type === 'test:fail' ? error?.stack : undefined,
    }) + '\n';
  }
}
