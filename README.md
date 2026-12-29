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

Files are split by build step, not by AWS service.

| File | What it holds |
| --- | --- |
| `ingest-buckets.tf` | The ingest and video buckets. Uploads land under `uploads/`, HLS output under `video/`. |
| `ingest-lambda.tf` | The job-submit function, its S3 trigger, and the roles it and MediaConvert use. |
| `lambda/ingest/handler.py` | Builds the MediaConvert job and calls `CreateJob`. The transcode ladder lives here. |
| `playback-cloudfront.tf` | Distribution, origin access controls, cache behaviours, and the WAF. |
| `playback-signing.tf` | CloudFront public key, key group, and the secret holding the private key. |
| `playback-auth.tf` | Cognito user pool and hosted UI, and the HTTP API with its JWT authorizer. |
| `playback-lambda.tf` | Lambda that mints signed cookies and lists videos. |
| `lambda/playback/handler.mjs` | Signs the cookies and lists the video bucket. |
| `spa.tf` | Private bucket holding the player page. |
| `spa/index.html` | SPA: Cognito sign-in, library, hls.js player. |

The transcode ladder lives in the Lambda, not in a MediaConvert job template.
Templates are a convenience for sharing one fixed set of settings across many
producers, which is the opposite of where this is heading: a production version
lets the uploader choose settings per video. That makes per-job settings the
right shape from the start. (The AWS provider has no job-template resource
either, so a template would mean Cloud Control API.)

## Usage

To generate the private key used for signing the cookie and assigning it to secrets manager:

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
```

Upload your video to the uploads prefix in your ingest bucket.

```bash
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

Open the player URL. The page lists whatever is in the video bucket and
plays it on click; `<player_url>#my-talk` goes straight to one video.
Transcoding takes roughly a minute, so a new upload appears on the next reload.

Output appears under `video/my-talk/` in the video bucket — the video id is
the source filename, lowercased and stripped of anything not `[a-z0-9-]`. The
MediaConvert destination ends in that id, so the manifests are named after it
too and not after the uploaded file. Re-uploading the same filename overwrites
the previous output.
