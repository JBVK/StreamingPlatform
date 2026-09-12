"""Submit a MediaConvert job for each file uploaded to the ingest bucket."""

import logging
import os
import re
import urllib.parse
from pathlib import PurePosixPath

import boto3

logger = logging.getLogger()
logger.setLevel(logging.INFO)

DELIVERY_BUCKET = os.environ["DELIVERY_BUCKET"]
OUTPUT_PREFIX = os.environ["OUTPUT_PREFIX"]
MEDIACONVERT_ROLE_ARN = os.environ["MEDIACONVERT_ROLE_ARN"]
SEGMENT_DURATION_SECONDS = int(os.environ["SEGMENT_DURATION_SECONDS"])
QUEUE_ARN = os.environ.get("QUEUE_ARN") or None

UNSAFE_CHARACTERS = re.compile(r"[^a-z0-9-]+")

# DescribeEndpoints is deprecated; the regional endpoint is resolved automatically.
mediaconvert = boto3.client("mediaconvert")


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


def video_id_from_key(key):
    """Derive a path-safe video id from the source filename.

    uploads/My Talk (final).mp4 -> my-talk-final
    """
    stem = PurePosixPath(key).stem.lower()
    video_id = UNSAFE_CHARACTERS.sub("-", stem).strip("-")

    if not video_id:
        raise ValueError(f"Could not derive a video id from key: {key}")

    return video_id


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


def handler(event, context):
    job_ids = [
        submit_job(
            record["s3"]["bucket"]["name"],
            urllib.parse.unquote_plus(record["s3"]["object"]["key"]),
        )
        for record in event["Records"]
    ]

    return {"jobIds": job_ids}
