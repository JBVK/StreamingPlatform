# The job-submit Lambda, line by line

This function is the only code in phase 1. It sits between the ingest bucket and
MediaConvert: S3 tells it a file arrived, it works out where the output should
go, and it submits a transcode job.

The whole file is 137 lines. Source:
`terraform/lambda/job_submit/handler.py`.

## Two scopes

Lambda code has two lifetimes, and the split matters for both cost and
correctness.

**Module scope** runs once when Lambda creates a new execution environment — a
*cold start*. **Handler scope** runs on every invocation. A warm container skips
module scope entirely and jumps straight to the handler.

You can see it in the logs. The first invocation:

```
REPORT Duration: 600.84 ms  Billed Duration: 1038 ms  Init Duration: 436.72 ms
```

That `Init Duration` is module scope. Anything expensive belongs up there, where
it is paid once per container rather than once per file.

## Configuration

```python
DELIVERY_BUCKET = os.environ["DELIVERY_BUCKET"]
OUTPUT_PREFIX = os.environ["OUTPUT_PREFIX"]
MEDIACONVERT_ROLE_ARN = os.environ["MEDIACONVERT_ROLE_ARN"]
SEGMENT_DURATION_SECONDS = int(os.environ["SEGMENT_DURATION_SECONDS"])
QUEUE_ARN = os.environ.get("QUEUE_ARN") or None
```

Terraform sets all five in `lambda.tf`. Four of them use `os.environ["X"]`, which
raises `KeyError` if the variable is missing.

That is deliberate. The tempting alternative is
`os.environ.get("DELIVERY_BUCKET", "my-bucket")`, which looks defensive and is
the opposite. A missing variable then becomes a function that starts cleanly,
submits jobs, and writes them somewhere wrong. Failing at cold start turns a
silent misconfiguration into an immediate, obvious error.

`QUEUE_ARN` is the one exception, because "no queue" is a legitimate state
meaning *use the account's Default queue*. Terraform cannot pass a null
environment variable, so it passes `""`, and `or None` converts that empty
string back into `None`.

## The sanitizer

```python
UNSAFE_CHARACTERS = re.compile(r"[^a-z0-9-]+")
```

Compiled once at module scope rather than on every call. The `+` is
load-bearing: it matches *runs* of unsafe characters, so `" (final)"` collapses
to a single `-` instead of one hyphen per character.

## The client

```python
# DescribeEndpoints is deprecated; the regional endpoint is resolved automatically.
mediaconvert = boto3.client("mediaconvert")
```

Built once and reused across invocations. Creating a boto3 client is not free —
it loads service definitions and resolves credentials — so doing it per
invocation adds latency for nothing.

The comment earns its place because almost every MediaConvert tutorial still
shows this:

```python
endpoints = boto3.client("mediaconvert").describe_endpoints()
client = boto3.client("mediaconvert", endpoint_url=endpoints["Endpoints"][0]["Url"])
```

MediaConvert used to require an account-specific endpoint. AWS now marks
`DescribeEndpoints` deprecated: *"Note that DescribeEndpoints is no longer
required. We recommend that you send your requests directly to the regional
endpoint instead."* A plain client does the right thing.

## The rendition ladder

```python
def rendition(name_modifier, width, height, max_bitrate, audio_bitrate):
    return {
        "NameModifier": name_modifier,
        "ContainerSettings": {"Container": "M3U8", "M3u8Settings": {}},
        "VideoDescription": {
            "Width": width,
            "Height": height,
            "CodecSettings": {
                "Codec": "H_264",
                "H264Settings": {
                    "RateControlMode": "QVBR",
                    "MaxBitrate": max_bitrate,
                    "QualityTuningLevel": "SINGLE_PASS_HQ",
                    "SceneChangeDetect": "TRANSITION_DETECTION",
                    "GopSizeUnits": "AUTO",
                },
            },
        },
        "AudioDescriptions": [
            {
                "AudioSourceName": "Audio Selector 1",
                "CodecSettings": {
                    "Codec": "AAC",
                    "AacSettings": {
                        "Bitrate": audio_bitrate,
                        "CodingMode": "CODING_MODE_2_0",
                        "SampleRate": 48000,
                    },
                }
            }
        ],
    }


RENDITIONS = [
    rendition("_1080p", 1920, 1080, 5_000_000, 128_000),
    rendition("_480p", 854, 480, 1_500_000, 96_000),
]
```

A factory function, because the two renditions differ in five values and share
about thirty lines. `RENDITIONS` is built at import time, so the cost is per
cold start rather than per job.

The settings worth understanding:

**`NameModifier`** is appended to each output's filename, which is what produces
`testupload_1080p.m3u8` and `testupload_480p.m3u8`. It is required when an
output group has more than one output — without it both renditions would write
to the same name.

**`QVBR`** — quality-defined variable bitrate. You give a ceiling with
`MaxBitrate` and MediaConvert spends bits only where the picture needs them. A
static talking-head clip comes in well under the ceiling; a fast-moving scene
uses it. For video on demand this is almost always the right mode. `CBR` holds a
constant rate and wastes bits on easy content.

**`QualityTuningLevel: SINGLE_PASS_HQ`** — better quality than plain
`SINGLE_PASS` at moderate extra cost. `MULTI_PASS_HQ` is better still and
roughly doubles encoding time.

**`GopSizeUnits: AUTO`** lets MediaConvert place keyframes. The alternative is
specifying `GopSize` in frames, which bakes in an assumption about the source
framerate — a GOP of 90 frames is 3 seconds at 30fps but 1.5 at 60fps. `AUTO`
avoids the trap.

**`AudioSourceName`** names which input audio to use. See the audio section
below; this line exists because of a bug.

## Deriving the video id

```python
def video_id_from_key(key):
    """Derive a path-safe video id from the source filename.

    uploads/My Talk (final).mp4 -> my-talk-final
    """
    stem = PurePosixPath(key).stem.lower()
    video_id = UNSAFE_CHARACTERS.sub("-", stem).strip("-")

    if not video_id:
        raise ValueError(f"Could not derive a video id from key: {key}")

    return video_id
```

`PurePosixPath` rather than `Path` because S3 keys are always POSIX-style, even
if the Lambda ran on Windows. `.stem` strips both the directory and the
extension: `uploads/test.mp4` becomes `test`.

`.strip("-")` cleans up the edges. `"(hello).mp4"` sanitizes to `-hello-`, and
the strip makes it `hello`.

The `ValueError` guard catches names that sanitize to nothing at all — `"___.mp4"`
or a purely non-Latin filename. Without it the job would write to `video//`,
with an empty path segment. An explicit error is easier to diagnose than output
that lands in a strange place.

This mapping is deliberately predictable: `test.mp4` produces `video/test/`. The
cost is that re-uploading the same filename overwrites the previous output. That
is fine for a reference build. A production version mints a real id and stores
the original filename alongside it.

## Building the job

```python
def job_settings(source_url, video_id):
    return {
        "Inputs": [
            {
                "FileInput": source_url,
                "AudioSelectors": {
                    "Audio Selector 1": {"DefaultSelection": "DEFAULT"}
                },
            }
        ],
        "OutputGroups": [
            {
                "Name": "HLS",
                "OutputGroupSettings": {
                    "Type": "HLS_GROUP_SETTINGS",
                    "HlsGroupSettings": {
                        "Destination": f"s3://{DELIVERY_BUCKET}/{OUTPUT_PREFIX}{video_id}/",
                        "SegmentLength": SEGMENT_DURATION_SECONDS,
                        "MinSegmentLength": 0,
                        "SegmentControl": "SEGMENTED_FILES",
                        "ManifestDurationFormat": "INTEGER",
                        "DirectoryStructure": "SINGLE_DIRECTORY",
                    },
                },
                "Outputs": RENDITIONS,
            }
        ],
    }
```

**`Destination`** ends with a slash. MediaConvert treats a trailing slash as a
folder; without it, `video/test` becomes a filename prefix and the output lands
as `video/test_1080p.m3u8` at the top level instead of inside `video/test/`.

**`SegmentControl: SEGMENTED_FILES`** writes separate `.ts` files. The
alternative, `SINGLE_FILE`, produces one file per rendition with byte-range
offsets in the playlist. Segmented files are the classic HLS layout and cache
more simply at a CDN.

**`DirectoryStructure: SINGLE_DIRECTORY`** puts every rendition flat in one
folder rather than creating a subfolder per rendition. It keeps the CloudFront
path in phase 2 simple: everything for one video lives under one prefix.

For `test.mp4` the result is:

```
video/test/
├── test.m3u8            <- master playlist, the URL a player opens
├── test_1080p.m3u8      <- rendition playlist
├── test_1080p_00001.ts  <- segments, SegmentLength seconds each
├── test_480p.m3u8
└── test_480p_00001.ts
```

## The audio selector

These two pieces work as a pair:

```python
# on the input
"AudioSelectors": {"Audio Selector 1": {"DefaultSelection": "DEFAULT"}}

# on each output
"AudioSourceName": "Audio Selector 1"
```

Both exist because of a bug that only appears with more than one rendition.

The original code had neither. Every job failed:

```
Error 1040: Invalid selector_sequence_id [0] specified for audio_description [1].
```

An `AudioDescription` without `AudioSourceName` implicitly binds to "Audio
Selector 1". The AWS SDK docs are explicit: *"If no audio_source_name is
specified, then 'Audio Selector 1' will be chosen automatically."* But the input
declared no selectors at all, so there was nothing to bind to. The first output
survived; the second — `audio_description [1]`, zero-indexed — did not.

A single-rendition job would have worked, which makes this a good trap. The fix
is to declare the selector on the input and reference it by name from each
output. `DefaultSelection: DEFAULT` marks it as the fallback, so outputs still
get audio if a source has an unusual track layout.

This error is invisible from the Lambda. See the last section.

## Submitting

```python
def submit_job(bucket, key):
    video_id = video_id_from_key(key)

    job = {
        "Role": MEDIACONVERT_ROLE_ARN,
        "Settings": job_settings(f"s3://{bucket}/{key}", video_id),
        "UserMetadata": {"video_id": video_id, "source_key": key},
    }

    if QUEUE_ARN:
        job["Queue"] = QUEUE_ARN

    job_id = mediaconvert.create_job(**job)["Job"]["Id"]

    logger.info("Submitted job %s for %s -> %s", job_id, key, video_id)
    return job_id
```

**`Role`** is the MediaConvert service role from `iam.tf`. The Lambda does not
read the video or write the output — it hands MediaConvert a role, and
MediaConvert assumes it to do both. That indirection is why the Lambda's policy
needs `iam:PassRole`, scoped to that one role and that one service:

```hcl
statement {
  sid       = "PassMediaConvertRole"
  actions   = ["iam:PassRole"]
  resources = [aws_iam_role.mediaconvert.arn]

  condition {
    test     = "StringEquals"
    variable = "iam:PassedToService"
    values   = ["mediaconvert.amazonaws.com"]
  }
}
```

`mediaconvert:CreateJob` sits next to it with `Resource: "*"`, which looks loose
and is not: a job ARN does not exist until the job is created, so there is
nothing narrower to name. The `PassRole` statement is what actually bounds the
blast radius — the Lambda can only ever hand out one role, to one service.

**`Queue`** is added conditionally. Passing `Queue: None` is not the same as
omitting the key; omitting it means the account's Default queue.

**`UserMetadata`** has no effect on transcoding. It is key-value data carried on
the job and echoed back in the EventBridge event when the job finishes. That is
the phase 2 hook: a completion handler receives `video_id` directly instead of
re-deriving it from the output path.

## The handler

```python
def handler(event, context):
    job_ids = [
        submit_job(
            record["s3"]["bucket"]["name"],
            urllib.parse.unquote_plus(record["s3"]["object"]["key"]),
        )
        for record in event["Records"]
    ]

    return {"jobIds": job_ids}
```

The entry point, matching `handler = "handler.handler"` in `lambda.tf` — file
`handler.py`, function `handler`.

S3 delivers a batch, so `event["Records"]` is a list. In practice it nearly
always holds one record, but iterating costs nothing and handles the case where
it does not.

**`unquote_plus` is the subtle line.** S3 URL-encodes object keys in event
notifications, and encodes spaces as `+`. A file named `my talk.mp4` arrives as
`uploads/my+talk.mp4`. Skip the decode and MediaConvert receives a path to a
file that does not exist, failing with a misleading "input not found" — for a
file you can plainly see in the bucket.

`unquote_plus` rather than `unquote` because only the former converts `+` back
to a space.

The return value goes nowhere. S3 event notifications are asynchronous and
ignore the response; it is there for manual test invocations.

## What "success" means here

This is the thing worth taking away.

`create_job` returning a job id means **MediaConvert accepted the request**. It
does not mean the job ran, or that any output exists. The Lambda logs
"Submitted job", returns, and is finished. Validation, transcoding and writing
to S3 all happen afterwards, with no further involvement from this code.

So when the audio bug was live, the system looked like this:

- the upload succeeded
- the Lambda ran twice, in about 600ms, with zero errors
- the logs said `Submitted job 1789204475149-4w2r2g for uploads/testupload.mp4`
- CloudWatch reported 2 invocations, 0 errors
- the delivery bucket stayed empty

Every signal the Lambda produces said success, because from the Lambda's point
of view it *was* a success. The failure is only visible on the job itself:

```bash
aws mediaconvert get-job --id 1789204475149-4w2r2g \
  --query 'Job.[Status,ErrorCode,ErrorMessage]'
```

This is the gap phase 2 should close first. An EventBridge rule on MediaConvert
job state changes catches `COMPLETE` and `ERROR` and routes them somewhere you
will actually look — which is also where `UserMetadata` pays off.
