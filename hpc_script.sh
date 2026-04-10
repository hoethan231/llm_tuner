#!/bin/bash
#SBATCH --job-name=parameter-golf
#SBATCH --partition=nsfqm
#SBATCH --nodes=4
#SBATCH --gres=gpu:h100:1
#SBATCH --cpus-per-task=8
#SBATCH --ntasks-per-node=1
#SBATCH --mem=64G
#SBATCH --time=02:00:00
#SBATCH --output=/home/017157582/parameter-golf/logs/%j_out.txt
#SBATCH --error=/home/017157582/parameter-golf/logs/%j_err.txt
#SBATCH --mail-user=email@sjsu.edu
#SBATCH --mail-type=END

module purge

module load python3/3.12.12
module load ml/torch/2.6

source ~/parameter-golf/.venv/bin/activate

cd ~/parameter-golf

export MASTER_ADDR=$(scontrol show hostnames "$SLURM_JOB_NODELIST" | head -n 1)
export MASTER_PORT=$((20000 + SLURM_JOB_ID % 20000))

export RUN_ID="pg_13shard_${SLURM_JOB_ID}"
export DATA_PATH="./data/datasets/fineweb10B_sp1024"
export TOKENIZER_PATH="./data/tokenizers/fineweb_1024_bpe.model"

srun torchrun \
  --nnodes=$SLURM_NNODES \
  --nproc_per_node=1 \
  --node_rank=$SLURM_NODEID \
  --master_addr=$MASTER_ADDR \
  --master_port=$MASTER_PORT \
  train_gpt.py
