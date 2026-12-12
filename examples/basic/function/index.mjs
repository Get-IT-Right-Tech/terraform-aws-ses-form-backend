// Placeholder handler for the example. A real one checks the origin and the
// fields, counts submissions in RATE_TABLE, sends with SES, and logs
// {"outcome":"send_failed"} when the send fails so the alarm fires.
export async function handler() {
  return { statusCode: 200, headers: { 'content-type': 'application/json' }, body: '{"ok":true}' };
}
