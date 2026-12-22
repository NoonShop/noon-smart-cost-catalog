// Runs one server function (its index.ts calls Deno.serve(handler)) on the port given: deno run serve_fn.ts <port> <index.ts>
const [port, file] = Deno.args;
const serve = Deno.serve.bind(Deno) as (...a: unknown[]) => unknown;
// deno-lint-ignore no-explicit-any
(Deno as any).serve = (h: unknown) => serve({ port: Number(port), hostname: "127.0.0.1", onListen() {} }, h);
await import(new URL(file, `file://${Deno.cwd()}/`).href);
