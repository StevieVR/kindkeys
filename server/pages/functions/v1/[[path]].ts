// Every /v1/... request goes to the API.
import { api } from "../../api.ts";

export const onRequest = api;
