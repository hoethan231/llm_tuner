#!/bin/bash
# poll_job.sh — Block until a SLURM job leaves the queue.
#
# Usage:
#   bash poll_job.sh <job_id> [interval_seconds]
#
# Arguments:
#   job_id           — SLURM job ID returned by sbatch
#   interval_seconds — How often to check (default: 30)
#
# Exit codes:
#   0 — Job is no longer in the queue (finished, failed, or cancelled)
#   1 — No job ID provided
#
# How it works:
#   `squeue -j <id> -h` returns one line while the job is queued or running,
#   and returns nothing (empty) once the job is gone. We loop until empty.
#
# Claude Code calls it like this:
#   ssh -tt hpc "bash ~/parameter-golf/poll_job.sh $JOB_ID 30"

set -euo pipefail

JOB_ID="${1:-}"
INTERVAL="${2:-30}"

if [[ -z "$JOB_ID" ]]; then
    echo "Usage: $0 <job_id> [interval_seconds]" >&2
    exit 1
fi

echo "[poll] Watching job $JOB_ID, checking every ${INTERVAL}s..."

ELAPSED=0
while true; do
    QUEUE_LINE=$(squeue -j "$JOB_ID" -h 2>/dev/null || true)

    if [[ -z "$QUEUE_LINE" ]]; then
        echo "[poll] Job $JOB_ID is no longer in the queue after ~${ELAPSED}s."
        exit 0
    fi

    STATE=$(echo "$QUEUE_LINE" | awk '{print $5}')
    echo "[poll] ${ELAPSED}s — job $JOB_ID state: ${STATE:-?}"

    sleep "$INTERVAL"
    ELAPSED=$(( ELAPSED + INTERVAL ))
done