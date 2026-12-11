# PDL::ML::Tensor

Device-resident tensor abstraction for `PDL::ML` (a Perl/PDL analog to
`torch.Tensor` / `cupy.ndarray` / `mlx.core.array`) that converts cleanly
to and from `PDL` ndarrays, with pluggable device backends (`CPU` pure-PDL
with reverse-mode autograd, `LibTorch` CUDA/MPS/ROCm slot, and extension
slots for `GGML` and `MLX`).
