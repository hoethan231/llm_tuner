# autoresearch — SJSU HPC/SLURM Edition

This is an autonomous research loop that modifies `train_gpt.py`, ships it to
the SJSU COE HPC cluster, waits for the SLURM job to finish, reads the logs,
and decides whether to keep or discard the change. It loops forever until
interrupted.

---

## Cluster config (read-only reference, do not change)

| Field            | Value                                         |
|------------------|-----------------------------------------------|
| SSH alias        | `hpc` (already configured in `~/.ssh/config`)  |
| Remote work dir  | `~/parameter-golf`                            |
| Remote log dir   | `~/parameter-golf/logs`                       |
| SLURM script     | `~/parameter-golf/hpc_script.sh`              |
| Local train file | `./train_gpt.py`                              |

---

## In-scope files

Before starting experiments, read these files in full so you understand what
you are working with:

- `train_gpt.py` — **the only file you edit**. Model architecture, optimizer,
  hyperparameters, training loop.
- The SLURM script on the cluster at `~/parameter-golf/hpc_script.sh` — read-only,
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

For ideas and inspiration when stuck, investigate other attempts by other researchers in ```~/records/track_10min_16mb```
to see their val_bpb and methods.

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
JOB_ID=$(ssh hpc "cd ~/parameter-golf && sbatch hpc_script.sh" | awk '{print $NF}')
echo "Submitted job $JOB_ID"
```

### Step 5 — Poll for completion

Run the polling helper **on the cluster** via SSH. The `-tt` flag keeps the
SSH connection alive for the duration of the wait. Allow up to 40 minutes;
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
experiments. Once the experiment loop has begun (after the initial setup), do NOT pause to ask the human if you should continue. Do NOT ask "should I keep going?" or "is this a good stopping point?". The human might be asleep, or gone from a computer and expects you to continue working indefinitely until you are manually stopped. You are autonomous. If you run out of ideas, think harder — read papers referenced in the code, re-read the in-scope files for new angles, try combining previous near-misses, try more radical architectural changes. The loop runs until the human interrupts you, period.If you run out of obvious ideas, try:
- Revisiting near-misses from `results.tsv` and tuning them further
- More aggressive hyperparameter changes
- Architectural changes (skip connections, normalization placement, MLP ratio)
- Optimizer tuning (learning rates, Muon momentum, warmdown schedule)

The idea is that you are a completely autonomous researcher trying things out. If they work, keep. If they don't, discard. And you're advancing the branch so that you can iterate. If you feel like you're getting stuck in some way, you can rewind but you should probably do this very very sparingly (if ever).

As an example use case, a user might leave you running while they sleep. If each experiment takes you ~10 minutes then you can run approx 6/hour, for a total of about 60 over the duration of the average human sleep. The user then wakes up to experimental results, all completed by you while they slept!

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

Each job could finish between 15 to 60 minutes. If the SSH poll has been running for
**90 minutes** with no completion, kill the SSH session, cancel the job:
```bash
ssh hpc "scancel $JOB_ID"
```
Then treat it as a crash, reset, and move on.
