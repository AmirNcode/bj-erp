/** Server components only. Labels must be constants without user data. */
export async function timed<T>(label: string, work: () => Promise<T>): Promise<T> {
  if (process.env.BJ_PERF_LOG === '0') return work();
  const start = performance.now();
  try {
    return await work();
  } finally {
    const ms = performance.now() - start;
    if (ms >= 1) console.info(`perf ${label} ${Math.round(ms)}ms`);
  }
}
