#!/bin/bash
#SBATCH --job-name=parameter-golf
#SBATCH --partition=nsfqm
#SBATCH --gres=gpu:h100:1
#SBATCH --cpus-per-task=2
#SBATCH --mem=16G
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

export RUN_ID="pg_13shard_${SLURM_JOB_ID}"
export DATA_PATH="./data/datasets/fineweb10B_sp1024"
export TOKENIZER_PATH="./data/tokenizers/fineweb_1024_bpe.model"
export VOCAB_SIZE=1024
export VAL_LOSS_EVERY=0

torchrun --standalone --nproc_per_node=1 train_gpt.py
