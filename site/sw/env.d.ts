// share.ts reads one build-time constant through process.env; esbuild
// replaces it (scripts/build-sw.mjs), so nothing of Node is in the worker.
declare const process: { env: Record<string, string | undefined> };
