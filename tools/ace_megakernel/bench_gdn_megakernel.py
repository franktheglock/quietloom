"""Microbenchmark for the fused GDN decode+norm megakernel (Qwen3.5-2B shapes).

Run with the ACE Music V1 Flash environment (PYTHONPATH=<ace checkout>;<ace checkout>/src):
    ACEMUSIC_NANOVLLM_GDN_MEGAKERNEL=0 python bench_gdn_megakernel.py
    ACEMUSIC_NANOVLLM_GDN_MEGAKERNEL=1 python bench_gdn_megakernel.py

Measured on AMD Radeon RX 9070 XT, PyTorch 2.14.0+rocm10.1.0, triton-windows 3.9.0.post30:
    two launches (_gdn_decode_kernel + _gated_norm_kernel)   ~137 us/visit
    fused megakernel (_gdn_decode_norm_megakernel, 1 launch) ~87 us/visit  (1.57x)
with identical bfr16 outputs (max abs diff 0.0) and float32 state max diff <= 1.1e-8.
Qwen3.5-2B runs 24 linear-attention visits per token, so the fused path removes 24 launches
and 24 intermediate head-output buffers per decoded token.
"""
import time
import torch
from acemusic.backend.pytorch.nanovllm import gdn

torch.manual_seed(0)
heads, kd, vd = 16, 128, 128
conv_dim = heads * kd * 2 + heads * vd
mixed = torch.randn(conv_dim, device="cuda", dtype=torch.bfloat16) * 0.1
beta = torch.rand(heads, device="cuda", dtype=torch.bfloat16) + 0.1
a = torch.randn(heads, device="cuda", dtype=torch.bfloat16) * 0.1
z = torch.randn(heads, vd, device="cuda", dtype=torch.bfloat16)
state = torch.randn(1, heads, kd, vd, device="cuda", dtype=torch.float32) * 0.01
A_log = torch.randn(heads, device="cuda", dtype=torch.bfloat16) * 0.1
dt_bias = torch.ones(heads, device="cuda", dtype=torch.bfloat16)
weight = torch.ones(vd, device="cuda", dtype=torch.bfloat16)

for _ in range(200):
    gdn.fused_decode(mixed, beta, a, z, state, A_log, dt_bias, weight, 1e-6, torch.bfloat16)
torch.cuda.synchronize()
n = 2000
t0 = time.perf_counter()
for _ in range(n):
    out = gdn.fused_decode(mixed, beta, a, z, state, A_log, dt_bias, weight, 1e-6, torch.bfloat16)
torch.cuda.synchronize()
print("megakernel" if gdn.GDN_MEGAKERNEL else "two-launch", round((time.perf_counter() - t0) / n * 1e6, 2), "us/visit", tuple(out.shape))
