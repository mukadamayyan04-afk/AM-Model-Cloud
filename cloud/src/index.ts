import {
  S3Client,
  PutObjectCommand,
  GetObjectCommand,
} from "@aws-sdk/client-s3";
import { getSignedUrl } from "@aws-sdk/s3-request-presigner";

interface Env {
  R2_BUCKET: R2Bucket;
  R2_ACCOUNT_ID: string;
  R2_BUCKET_NAME: string;
  R2_ACCESS_KEY_ID: string;
  R2_SECRET_ACCESS_KEY: string;
  APP_ACCESS_TOKEN: string;
}

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers": "Authorization, Content-Type",
  "Access-Control-Max-Age": "86400",
};

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...cors, "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
  });
}

function safeName(value: unknown): string {
  const name = String(value ?? "model.bin").split(/[\\/]/).pop() ?? "model.bin";
  return name.replace(/[^a-zA-Z0-9._-]/g, "_").slice(0, 140) || "model.bin";
}

function validKey(value: string): boolean {
  return value.startsWith("models/") && !value.includes("..") && value.length < 1024;
}

function s3(env: Env): S3Client {
  return new S3Client({
    region: "auto",
    endpoint: `https://${env.R2_ACCOUNT_ID}.r2.cloudflarestorage.com`,
    credentials: {
      accessKeyId: env.R2_ACCESS_KEY_ID,
      secretAccessKey: env.R2_SECRET_ACCESS_KEY,
    },
  });
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });

    const url = new URL(request.url);
    if (url.pathname === "/health" && request.method === "GET") {
      return json({ ok: true, service: "AM Model Cloud API" });
    }

    const auth = request.headers.get("Authorization") ?? "";
    if (!env.APP_ACCESS_TOKEN || auth !== `Bearer ${env.APP_ACCESS_TOKEN}`) {
      return json({ error: "Unauthorized" }, 401);
    }

    try {
      if (url.pathname === "/api/models" && request.method === "GET") {
        const page = await env.R2_BUCKET.list({ prefix: "models/", limit: 1000 });
        return json({
          models: page.objects.map((object) => ({
            key: object.key,
            name: object.key.split("/").pop() ?? object.key,
            size: object.size,
            uploadedAt: object.uploaded.toISOString(),
          })),
          truncated: page.truncated,
        });
      }

      if (url.pathname === "/api/upload-url" && request.method === "POST") {
        const body = await request.json() as { name?: string; contentType?: string; size?: number };
        const size = Number(body.size ?? 0);
        if (!Number.isFinite(size) || size <= 0 || size > 5 * 1024 * 1024 * 1024) {
          return json({ error: "File must be between 1 byte and 5 GB for this upload method." }, 413);
        }
        const name = safeName(body.name);
        const contentType = String(body.contentType ?? "application/octet-stream").slice(0, 120);
        const key = `models/${crypto.randomUUID()}-${name}`;
        const command = new PutObjectCommand({
          Bucket: env.R2_BUCKET_NAME,
          Key: key,
          ContentType: contentType,
        });
        const uploadUrl = await getSignedUrl(s3(env), command, { expiresIn: 900 });
        return json({ key, uploadUrl, expiresInSeconds: 900 });
      }

      if (url.pathname === "/api/download-url" && request.method === "GET") {
        const key = url.searchParams.get("key") ?? "";
        if (!validKey(key)) return json({ error: "Invalid object key." }, 400);
        const command = new GetObjectCommand({ Bucket: env.R2_BUCKET_NAME, Key: key });
        const downloadUrl = await getSignedUrl(s3(env), command, { expiresIn: 900 });
        return json({ downloadUrl, expiresInSeconds: 900 });
      }

      if (url.pathname === "/api/delete" && request.method === "POST") {
        const body = await request.json() as { key?: string };
        const key = String(body.key ?? "");
        if (!validKey(key)) return json({ error: "Invalid object key." }, 400);
        await env.R2_BUCKET.delete(key);
        return json({ deleted: true });
      }

      return json({ error: "Not found" }, 404);
    } catch (error) {
      return json({ error: error instanceof Error ? error.message : "Unexpected server error" }, 500);
    }
  },
};
