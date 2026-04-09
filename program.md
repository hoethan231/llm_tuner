# autoresearch — SJSU HPC/SLURM Edition

This is an autonomous research loop that modifies `train_gpt.py`, ships it to
the SJSU COE HPC cluster, waits for the SLURM job to finish, reads the logs,
and decides whether to keep or discard the change. It loops forever until
interrupted.

---

## Cluster config (read-only reference, do not change)

| Field            | Value                                         |
|------------------|-----------------------------------------------|
| SSH host         | `MY_ID@coe0hpc2.sjsu.edu`                     |
| Remote work dir  | `~/parameter-golf`                            |
| Remote log dir   | `~/parameter-golf/logs`                       |
| SLURM script     | `~/parameter-golf/run.sh`                     |
| Local train file | `./train_gpt.py`                              |
| SSH alias        | Configure `hpc` in `~/.ssh/config` (see Setup)|

---

## One-time setup (do this before the first run)

### 1. SSH config — passwordless access is mandatory

Add to `~/.ssh/config`:

```
Host hpc
  HostName coe0hpc2.sjsu.edu
  User MY_ID
  IdentityFile ~/.ssh/hpc_key
  ServerAliveInterval 60
  ServerAliveCountMax 10
```

Generate and install the key if not already done:
```bash
ssh-keygen -t ed25519 -f ~/.ssh/hpc_key -N ""
ssh-copy-id -i ~/.ssh/hpc_key.pub MY_ID@coe0hpc2.sjsu.edu
```

Verify it works with no password prompt:
```bash
ssh hpc "echo ok"
```

### 2. Create the polling helper on the cluster

```bash
ssh hpc "cat > ~/parameter-golf/poll_job.sh" << 'EOF'
#!/bin/bash
# Usage: bash poll_job.sh <job_id> [interval_seconds]
# Exits 0 when the job is no longer in the queue.
JOB_ID=$1
INTERVAL=${2:-30}
while squeue -j "$JOB_ID" -h 2>/dev/null | grep -q "$JOB_ID"; do
    sleep "$INTERVAL"
done
EOF
ssh hpc "chmod +x ~/parameter-golf/poll_job.sh"
```

### 3. Verify the remote directory structure

```bash
ssh hpc "ls ~/parameter-golf/"
# Should show: run.sh, train_gpt.py, data/, logs/, poll_job.sh, .venv/
```

### 4. Set up the local git repo

```bash
git init          # if not already a repo
git add train_gpt.py
git commit -m "baseline: initial train_gpt.py"
```

### 5. Create results.tsv

```bash
printf 'commit\tval_bpb\tmemory_gb\tstatus\tdescription\n' > results.tsv
```

`results.tsv` is intentionally untracked by git. Never commit it.

---

## In-scope files

Before starting experiments, read these files in full so you understand what
you are working with:

- `train_gpt.py` — **the only file you edit**. Model architecture, optimizer,
  hyperparameters, training loop.
- The SLURM script on the cluster at `~/parameter-golf/run.sh` — read-only,
  do not modify. Controls job resources, environment, and how `train_gpt.py`
  is invoked.

Key constants set by the SLURM script (do not try to override from `train_gpt.py`):

| Env var               | Value             | Meaning                         |
|-----------------------|-------------------|---------------------------------|
| `ITERATIONS`          | 200               | Training steps                  |
| `TRAIN_BATCH_TOKENS`  | 8192              | Tokens per step                 |
| `VAL_BATCH_SIZE`      | 8192              | Tokens used for validation      |
| `VAL_LOSS_EVERY`      | 0                 | No mid-run val; only final eval |
| `TRAIN_LOG_EVERY`     | 20                | Train loss log cadence          |
| `VOCAB_SIZE`          | 1024              | Must match tokenizer            |
| `DATA_PATH`           | `./data/datasets/fineweb10B_sp1024` | |
| `TOKENIZER_PATH`      | `./data/tokenizers/fineweb_1024_bpe.model` | |

---

## The metric

The goal is to minimize **`val_bpb`** (validation bits-per-byte). Lower is better.
This is the tokenizer-agnostic compression metric printed at the end of each run.

To extract it from a log file:
```bash
grep "val_bpb:" logs/<jobid>_out.txt | tail -1
```

The final summary line looks like:
```
step:200/200 val_loss:X.XXXX val_bpb:X.XXXX train_time:...
```

Parse `val_bpb` from that line. If the line is absent, the run crashed.

---

## Experiment loop

### Step 1 — Check current state

```bash
git log --oneline -5          # where are we
cat results.tsv               # what has been tried
```

### Step 2 — Edit `train_gpt.py`

Modify `train_gpt.py` locally. This is the only file you change. Ideas:
model dimensions, number of layers, attention heads, optimizer hyperparameters,
activation functions, learning rate schedule, etc. Keep the hard line limit of
1500 lines (enforced by the repo).

### Step 3 — Ship to cluster

```bash
rsync -az train_gpt.py hpc:~/parameter-golf/train_gpt.py
```

### Step 4 — Submit the SLURM job

```bash
JOB_ID=$(ssh hpc "cd ~/parameter-golf && sbatch run.sh" | awk '{print $NF}')
echo "Submitted job $JOB_ID"
```

### Step 5 — Poll for completion

Run the polling helper **on the cluster** via SSH. The `-tt` flag keeps the
SSH connection alive for the duration of the wait. Allow up to 15 minutes;
kill and treat as failure if it exceeds that.

```bash
ssh -tt hpc "bash ~/parameter-golf/poll_job.sh $JOB_ID 30"
```

This blocks locally until the job leaves the SLURM queue (finished, failed,
or cancelled). It checks every 30 seconds.

As a safeguard, if the SSH connection drops, you can check manually:
```bash
ssh hpc "squeue -j $JOB_ID -h"   # empty = done
```

### Step 6 — Pull the logs

```bash
scp "hpc:~/parameter-golf/logs/${JOB_ID}_out.txt" ./run.log
scp "hpc:~/parameter-golf/logs/${JOB_ID}_err.txt" ./run_err.log 2>/dev/null || true
```

### Step 7 — Parse results

```bash
grep "val_bpb:" run.log | tail -1
```

Expected output format:
```
step:200/200 val_loss:3.1234 val_bpb:X.XXXX train_time:...ms step_avg:...ms
```

If this grep returns nothing:
- Check `run_err.log` for a Python traceback
- This counts as a **crash** — log it, `git reset --hard HEAD`, and move on

Also extract peak VRAM if reported:
```bash
grep "peak memory allocated" run.log
```

### Step 8 — Decide: keep or discard

Compare `val_bpb` to the best result so far in `results.tsv`.

- **Improved** (lower val_bpb): keep the commit, advance the branch
  ```bash
  git add train_gpt.py
  git commit -m "short description of what changed and val_bpb achieved"
  ```

- **Equal or worse**: discard
  ```bash
  git reset --hard HEAD
  ```

- **Crashed**: discard
  ```bash
  git reset --hard HEAD
  ```

### Step 9 — Log to results.tsv

Always log every run, including discards and crashes.

```
commit	val_bpb	memory_gb	status	description
```

- `commit`: 7-char short hash (`git rev-parse --short HEAD`)
- `val_bpb`: e.g. `1.234567` (use `0.000000` for crashes)
- `memory_gb`: peak VRAM in GB to 1 decimal (use `0.0` for crashes)
- `status`: `keep`, `discard`, or `crash`
- `description`: brief plain-English note on what was changed

Example:
```
a1b2c3d	1.234567	14.2	keep	baseline
b2c3d4e	1.228900	14.3	keep	increase num_layers 9→12
c3d4e5f	1.250000	14.2	discard	switch relu^2 to gelu
d4e5f6g	0.000000	0.0	crash	doubled model_dim OOM
```

### Step 10 — Loop back to Step 1

**Never stop.** Do not ask the human whether to continue. Do not pause between
experiments. If you run out of obvious ideas, try:
- Revisiting near-misses from `results.tsv` and tuning them further
- More aggressive hyperparameter changes
- Architectural changes (skip connections, normalization placement, MLP ratio)
- Optimizer tuning (learning rates, Muon momentum, warmdown schedule)

---

## Simplicity criterion

All else being equal, simpler is better. A 0.001 val_bpb improvement that adds
20 lines of complex code is probably not worth it. A 0.001 improvement from
*deleting* code is definitely worth it. Weigh complexity cost against gain.

---

## Constraints

- **Do not modify `run.sh`** on the cluster. It controls job resources and env.
- **Do not modify `prepare.py`** locally (evaluation harness — fixed).
- **Do not install new packages**. Use only what is already in `.venv`.
- `train_gpt.py` must stay under **1500 lines**.
- VRAM must not blow up dramatically (16 GB limit per the SLURM script).

---

## Timeout policy

Each job should finish in ~11 minutes. If the SSH poll has been running for
**15 minutes** with no completion, kill the SSH session, cancel the job:
```bash
ssh hpc "scancel $JOB_ID"
```
Then treat it as a crash, reset, and move on.