# StreamingPlatform

Code for a blog post on building a private video streaming platform on AWS.

Everything is in `terraform/`. You upload a video to a private S3 bucket, an S3
event triggers a Lambda, the Lambda submits a MediaConvert job, HLS renditions
land in a second private bucket, and CloudFront serves them to a small player
page.

Playback is private. Users sign in through a Cognito hosted UI; the SPA calls
an API Gateway route protected by a JWT authorizer, and a Lambda returns
CloudFront signed cookies plus the list of videos. Without those cookies the
`video/*` behaviour returns 403.

![Ingest](Docs/video-platform-ingest.png)

## How it fits together

| File | What it holds |
| --- | --- |
| `ingest.tf` | Private ingest bucket. Uploads land under `uploads/`. |
| `lifecycle.tf` | Expires source files after `upload_retention_days`. |
| `notifications.tf` | `s3:ObjectCreated:*` on the upload prefix, into the Lambda. |
| `lambda.tf` | The job-submit function, packaged from `lambda/job_submit/`. |
| `iam.tf` | Lambda execution role, and the role MediaConvert assumes. |
| `delivery.tf` | Private delivery bucket for the HLS output, versioned. |
| `cloudfront.tf` | Distribution, origin access control, cache behaviours. |
| `cloudfront/rewrite-list-request.js` | Rewrites `/videos` to the bucket root. |
| `web.tf` | Private bucket holding the player page. |
| `web/index.html` | SPA: Cognito sign-in, library, hls.js player. |
| `keygroup.tf` | CloudFront public key and key group for signed cookies. |
| `cognito.tf` | User pool, hosted UI domain, SPA client. |
| `api.tf` | HTTP API with a Cognito JWT authorizer. |
| `playback.tf` | Lambda that mints signed cookies and lists videos. |
| `secrets.tf` | Holds the RSA private key. |
| `outputs.tf` | The values phase 2 consumes. |

The transcode ladder lives in `lambda/job_submit/handler.py`, not in a
MediaConvert job template. Templates are a convenience for sharing one fixed set
of settings across many producers, which is the opposite of where this is
heading: a production version lets the uploader choose settings per video. That
makes per-job settings the right shape from the start. The Lambda builds the job
spec inline and calls `CreateJob`. (The AWS provider has no job-template
resource either, so a template would mean Cloud Control API.)

## Usage

```bash
openssl genrsa -out private.pem 2048
openssl rsa -in private.pem -pubout -out public.pem

cd terraform
terraform init
terraform apply \
  -var "signing_public_key=$(cat ../public.pem)" \
  -var "user_pool_domain_prefix=my-video-platform"

aws secretsmanager put-secret-value \
  --secret-id "$(terraform output -raw signing_secret_arn)" \
  --secret-string "file://../private.pem"

aws s3 cp my-talk.mp4 "s3://$(terraform output -raw ingest_bucket_name)/uploads/"

terraform output -raw player_url
```

Create a user, since the pool allows no self-registration:

```bash
aws cognito-idp admin-create-user \
  --user-pool-id "$(terraform output -raw user_pool_id)" \
  --username you@example.com \
  --user-attributes Name=email,Value=you@example.com Name=email_verified,Value=true \
  --message-action SUPPRESS

aws cognito-idp admin-set-user-password \
  --user-pool-id "$(terraform output -raw user_pool_id)" \
  --username you@example.com \
  --password 'ChooseSomethingLong1' --permanent
```

Open the player URL. The page lists whatever is in the delivery bucket and
plays it on click; `<player_url>#my-talk` goes straight to one video.
Transcoding takes roughly a minute, so a new upload appears on the next reload.

Output appears under `video/my-talk/` in the delivery bucket — the video id is
the source filename, lowercased and stripped of anything not `[a-z0-9-]`. The
MediaConvert destination ends in that id, so the manifests are named after it
too and not after the uploaded file. Re-uploading the same filename overwrites
the previous output.

Both buckets are created in the account regional namespace, so their names end
in `-<account-id>-<region>-an` and only your account can ever own them. State is
local; add a `backend` block if you want it remote.

## Notes for the post

- **Both buckets are private.** Public access blocked, SSE-S3 by default, and a
  bucket policy denying non-TLS requests. Nothing is publicly readable in phase
  1 — the delivery bucket gets its CloudFront origin access control in phase 2,
  where `delivery.tf` leaves the seam.
- **`mediaconvert:CreateJob` is scoped to `*`** because a job ARN does not exist
  until the job is created. The containment is the `iam:PassRole` statement next
  to it, which restricts the Lambda to passing exactly one role to exactly one
  service.
- **No `DescribeEndpoints` call.** Most tutorials still fetch an account-specific
  MediaConvert endpoint first. That operation is deprecated — send requests to
  the regional endpoint, which is what `boto3.client("mediaconvert")` does.
- **Only the delivery bucket is versioned.** Ingest is a staging area: a source
  file is transcoded once and expires on a lifecycle rule, and the uploader
  still has the original. Versioning belongs on the artifact that is expensive
  to regenerate and served to users, not on the disposable input.
- **Neither bucket is public.** CloudFront reads them through origin access
  control, authorised by a bucket policy condition on the distribution ARN, so
  S3 stays reachable only through the CDN.
- **The library comes from the playback Lambda**, not from the browser listing
  S3. The Lambda is already behind the JWT authorizer, so the catalog is only
  visible to someone signed in, and its `s3:ListBucket` grant is scoped to the
  `video/` prefix.
- **The playback API is routed through CloudFront**, not called directly. A
  cookie can only be set for its own domain, so an API on
  `*.execute-api.amazonaws.com` cannot set one the browser will send to
  `*.cloudfront.net`. The `/api/*` behaviour puts both on the same origin,
  which is also why the API needs no CORS configuration.
- **`OPTIONS` is not in `allowed_methods` on `video/*`.** CloudFront does not
  verify signed cookies on `OPTIONS` requests, so allowing it would leave an
  unauthenticated path to the segments.
- **Cache behaviours are ordered so the protected pattern is not shadowed.**
  First match wins, and a permissive earlier behaviour would silently defeat
  the key group.
- **The playback Lambda is Node, not Python.** Signing needs RSA, and Python's
  standard library has none — `cryptography` ships compiled binaries that must
  match Lambda's Linux runtime, so you would be cross-compiling or running
  Docker to build the zip. Node's `crypto` is part of the runtime.
- **`PriceClass_100`** restricts edge locations to North America and Europe,
  which is the cheapest tier. Delivery, not transcoding, dominates the bill
  once anyone is watching.
- **MediaConvert runs in the bucket region.** Keep `aws_region` consistent.
- **Buckets use the account regional namespace.** `bucket_namespace =
  "account-regional"` requires the `-<account-id>-<region>-an` name suffix, and
  in exchange no other AWS account can ever claim the name. The default is still
  the shared global namespace, where any name is first-come, first-served.

## Phase 2 seams

`outputs.tf` exports both bucket names and ARNs, the delivery bucket's regional
domain name, and the MediaConvert role ARN. `output_prefix` isolates `video/` as
the future CloudFront cache behaviour path.
