# Fixture: a compute module whose input is a list, compiled to list.spv with
#   pyshaderc list.py --target compute -o list.spv
class Bar:
    color: float4
    value: float


def main(uv: float2, bars: list[Bar]) -> float4:
    return bars[int(uv.x * float(len(bars)))].color
