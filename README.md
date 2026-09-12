# StreamingPlatform

Code for a blog post on building a private video streaming platform on AWS.

Phase 1 — ingest and transcoding — is in `terraform/`. You upload a video to a
private S3 bucket, an S3 event triggers a Lambda, the Lambda submits a
MediaConvert job, and HLS renditions land in a second private bucket.
CloudFront, Cognito and playback are phase 2.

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
cd terraform
terraform init
terraform apply

aws s3 cp my-talk.mp4 "s3://$(terraform output -raw ingest_bucket_name)/uploads/"
```

Output appears under `video/my-talk/` in the delivery bucket — the video id is
the source filename, lowercased and stripped of anything not `[a-z0-9-]`.
Re-uploading the same filename overwrites the previous output.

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
- **MediaConvert runs in the bucket region.** Keep `aws_region` consistent.
- **Buckets use the account regional namespace.** `bucket_namespace =
  "account-regional"` requires the `-<account-id>-<region>-an` name suffix, and
  in exchange no other AWS account can ever claim the name. The default is still
  the shared global namespace, where any name is first-come, first-served.

## Phase 2 seams

`outputs.tf` exports both bucket names and ARNs, the delivery bucket's regional
domain name, and the MediaConvert role ARN. `output_prefix` isolates `video/` as
the future CloudFront cache behaviour path.
