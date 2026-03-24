# Parameter Golf LLM Auto Tuner

Attempts to offload hyperparameter tuning to claude in an research loop inspired by Karpathy's autoresearch. Agent will make changes to `train_gbt.py`, evaluate performance, then commit improvements. The training will happen on a single H100 node submitted via SLURM job requests.