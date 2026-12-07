// GET /healthz: is the server up, and which version.
import { api } from "../api.ts";

export const onRequest = api;
