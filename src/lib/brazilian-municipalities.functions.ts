import { createServerFn } from "@tanstack/react-start";
import { getRequestHeader, setResponseHeader } from "@tanstack/react-start/server";
import { z } from "zod";
import {
  getPapeLemiVisitorMunicipality,
  searchPapeLemiMunicipalities,
} from "./brazilian-municipalities.server";

export const getPapeLemiVisitorLocation = createServerFn({ method: "GET" })
  .handler(async () => {
    setResponseHeader("Cache-Control", "private, no-store");
    try {
      return await getPapeLemiVisitorMunicipality({
        country: getRequestHeader("x-vercel-ip-country") ?? null,
        region: getRequestHeader("x-vercel-ip-country-region") ?? null,
        city: getRequestHeader("x-vercel-ip-city") ?? null,
      });
    } catch {
      return null;
    }
  });

export const searchPapeLemiMunicipalityOptions = createServerFn({ method: "GET" })
  .validator(z.object({ query: z.string().trim().min(2).max(100) }))
  .handler(async ({ data }) => {
    setResponseHeader("Cache-Control", "private, no-store");
    try {
      return await searchPapeLemiMunicipalities(data.query);
    } catch {
      return [];
    }
  });
