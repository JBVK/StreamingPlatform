import { createSign } from "node:crypto";
import { SecretsManagerClient, GetSecretValueCommand } from "@aws-sdk/client-secrets-manager";
import { S3Client, ListObjectsV2Command } from "@aws-sdk/client-s3";

const DISTRIBUTION_DOMAIN = process.env.DISTRIBUTION_DOMAIN;
const KEY_PAIR_ID = process.env.KEY_PAIR_ID;
const SECRET_ARN = process.env.SECRET_ARN;
const DELIVERY_BUCKET = process.env.DELIVERY_BUCKET;
const OUTPUT_PREFIX = process.env.OUTPUT_PREFIX;
const COOKIE_TTL_SECONDS = Number(process.env.COOKIE_TTL_SECONDS);

for (const [name, value] of Object.entries({
  DISTRIBUTION_DOMAIN, KEY_PAIR_ID, SECRET_ARN, OUTPUT_PREFIX, DELIVERY_BUCKET,
})) {
  if (!value) throw new Error(`Missing environment variable: ${name}`);
}

const secrets = new SecretsManagerClient({});
const s3 = new S3Client({});

let privateKey;

async function signingKey() {
  if (!privateKey) {
    const result = await secrets.send(new GetSecretValueCommand({ SecretId: SECRET_ARN }));
    privateKey = result.SecretString;
  }
  return privateKey;
}

// CloudFront's base64 variant, which is not base64url.
function cloudFrontBase64(buffer) {
  return buffer.toString("base64").replaceAll("+", "-").replaceAll("=", "_").replaceAll("/", "~");
}

function policyFor(resource, expiresAt) {
  return JSON.stringify({
    Statement: [
      { Resource: resource, Condition: { DateLessThan: { "AWS:EpochTime": expiresAt } } },
    ],
  });
}

async function listVideos() {
  const result = await s3.send(new ListObjectsV2Command({
    Bucket: DELIVERY_BUCKET,
    Prefix: OUTPUT_PREFIX,
    Delimiter: "/",
  }));

  return (result.CommonPrefixes ?? [])
    .map((entry) => entry.Prefix.slice(OUTPUT_PREFIX.length).replace(/\/$/, ""))
    .filter(Boolean);
}

export async function handler() {
  const expiresAt = Math.floor(Date.now() / 1000) + COOKIE_TTL_SECONDS;
  const resource = `https://${DISTRIBUTION_DOMAIN}/${OUTPUT_PREFIX}*`;
  const policy = policyFor(resource, expiresAt);

  // SHA-1 is what CloudFront verifies with unless a CloudFront-Hash-Algorithm
  // cookie says otherwise.
  const signature = createSign("RSA-SHA1").update(policy).sign(await signingKey());

  const cookies = {
    "CloudFront-Policy": cloudFrontBase64(Buffer.from(policy)),
    "CloudFront-Signature": cloudFrontBase64(signature),
    "CloudFront-Key-Pair-Id": KEY_PAIR_ID,
  };

  return {
    statusCode: 200,
    headers: { "content-type": "application/json", "cache-control": "no-store" },
    cookies: Object.entries(cookies).map(
      ([name, value]) => `${name}=${value}; Path=/; Secure; HttpOnly; SameSite=Lax`
    ),
    body: JSON.stringify({ expiresAt, videos: await listVideos() }),
  };
}
