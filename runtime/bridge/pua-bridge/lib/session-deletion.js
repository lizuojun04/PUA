import { canDeleteSession, deleteSession } from './agents/harnesses/dsh/deletion.js';

const ROOT = "/pua/v1/sessions";
const STATUS = { "session-active": 409, "session-related": 409, "writer-held": 409,
  "not-found": 404, unavailable: 503, failed: 500 };
const errorBody = (code, message) => ({ error: { code, message } });

export function createSessionDeletion(ctx, { readBody, send }) {
  return {
    async handle(req, res, path) {
      if (path !== `${ROOT}/deletion` && path !== `${ROOT}/delete`) return false;
      if (path === `${ROOT}/deletion`) {
        if (req.method !== "GET") send(res, 405, errorBody("unavailable", "Use GET."));
        else send(res, 200, { supported: canDeleteSession(ctx), version: 1 });
        return true;
      }
      if (req.method !== "POST") {
        req.resume();
        send(res, 405, errorBody("unavailable", "Use POST."));
        return true;
      }
      if (!canDeleteSession(ctx)) {
        req.resume();
        send(res, 503, errorBody("unavailable", "This DSH storage backend does not support deletion."));
        return true;
      }
      if (String(req.headers["content-type"]).split(";", 1)[0].trim().toLowerCase() !== "application/json") {
        req.resume();
        send(res, 415, errorBody("failed", "Content-Type must be application/json."));
        return true;
      }
      let id;
      try {
        const body = JSON.parse((await readBody(req, 4096)).toString("utf8"));
        if (body === null || typeof body !== "object" || Array.isArray(body)
          || Object.keys(body).length !== 1 || typeof body.sessionId !== "string"
          || body.sessionId.length === 0 || body.sessionId.length > 256
          || /[\u0000-\u001f\u007f]/.test(body.sessionId)) throw new Error("Invalid sessionId.");
        id = body.sessionId;
      } catch (error) {
        send(res, error?.status === 413 ? 413 : 400, errorBody("failed", "Expected {sessionId: string}."));
        return true;
      }
      try {
        await deleteSession(ctx, id);
        send(res, 200, { deleted: true, sessionId: id });
      } catch (error) {
        const code = Object.hasOwn(STATUS, error?.code) ? error.code : "failed";
        const message = code === "failed" ? "DSH could not confirm deletion. Refresh the session list." : error.message;
        send(res, STATUS[code], errorBody(code, message));
      }
      return true;
    },
  };
}
