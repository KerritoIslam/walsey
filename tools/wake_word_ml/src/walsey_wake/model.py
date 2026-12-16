"""Lightweight depthwise-separable CNN for a 64x128 log-Mel window.

Chosen over openWakeWord-style stacks because it needs no pretrained weights,
trains on a few hundred personal samples, exports as one small ONNX graph and
runs comfortably on a phone CPU. The graph is fixed-shape: one 1.28 s window in,
one probability out.
"""

from __future__ import annotations

import torch
from torch import nn


class DepthwiseSeparable(nn.Module):
    def __init__(self, in_channels: int, out_channels: int, stride: int = 1):
        super().__init__()
        self.depthwise = nn.Conv2d(
            in_channels,
            in_channels,
            kernel_size=3,
            stride=stride,
            padding=1,
            groups=in_channels,
            bias=False,
        )
        self.bn_depthwise = nn.BatchNorm2d(in_channels)
        self.pointwise = nn.Conv2d(in_channels, out_channels, kernel_size=1, bias=False)
        self.bn_pointwise = nn.BatchNorm2d(out_channels)

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        x = nn.functional.relu6(self.bn_depthwise(self.depthwise(x)))
        return nn.functional.relu6(self.bn_pointwise(self.pointwise(x)))


class WakeDSCNN(nn.Module):
    """~34 k parameters; input ``[B, 1, 64, 128]``, logits ``[B, 1]``."""

    def __init__(self, dropout: float = 0.2):
        super().__init__()
        self.features = nn.Sequential(
            nn.Conv2d(1, 32, kernel_size=3, padding=1, bias=False),
            nn.BatchNorm2d(32),
            nn.ReLU6(inplace=True),
            DepthwiseSeparable(32, 64, stride=2),
            DepthwiseSeparable(64, 64, stride=1),
            DepthwiseSeparable(64, 128, stride=2),
            DepthwiseSeparable(128, 128, stride=1),
        )
        self.pool = nn.AdaptiveAvgPool2d(1)
        self.dropout = nn.Dropout(dropout)
        self.classifier = nn.Linear(128, 1)

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        x = self.features(x)
        x = self.pool(x).flatten(1)
        x = self.dropout(x)
        return self.classifier(x)


class ExportWrapper(nn.Module):
    """Applies the sigmoid inside the graph so runtime output is a probability."""

    def __init__(self, model: WakeDSCNN):
        super().__init__()
        self.model = model

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        return torch.sigmoid(self.model(x))


def parameter_count(model: nn.Module) -> int:
    return sum(parameter.numel() for parameter in model.parameters())
