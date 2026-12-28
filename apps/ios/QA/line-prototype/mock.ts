// The status API with one saved day (status.json), for the line page prototype. `bun QA/line-prototype/mock.ts`
Bun.serve({
  port: 8799,
  fetch(request) {
    return new URL(request.url).pathname.endsWith("/service-status")
      ? new Response(Bun.file(import.meta.dir + "/status.json"), { headers: { "content-type": "application/json" } })
      : new Response("{}", { status: 404 })
  },
})
