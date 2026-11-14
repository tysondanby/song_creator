# src/dsp/delay.jl
# Fractional delay line with cubic (Hermite) interpolation, used by the plucked-string
# model, chorus, delay, and reverb.

mutable struct DelayLine
    buf::Vector{Float64}
    w::Int          # next write index (1-based)
    mask::Int       # length is a power of two
end

function DelayLine(max_samples::Integer)
    n = nextpow(2, max(Int(max_samples) + 4, 8))
    return DelayLine(zeros(n), 1, n - 1)
end

@inline function write!(d::DelayLine, x::Float64)
    @inbounds d.buf[d.w] = x
    d.w = (d.w & d.mask) + 1
    return d
end

"""
Read `delay` samples back from the most recently written sample (`delay = 0` is the
newest; fractional allowed). Keep `delay ≥ 1` so the interpolator never touches the
slot about to be overwritten.
"""
@inline function read(d::DelayLine, delay::Float64)
    pos = d.w - 1 - delay          # position of the wanted sample in the write timeline
    i = floor(Int, pos)
    f = pos - i
    b = d.buf
    m = d.mask
    @inbounds begin
        xm1 = b[((i - 1 - 1) & m) + 1]
        x0  = b[((i - 1) & m) + 1]
        x1  = b[((i) & m) + 1]
        x2  = b[((i + 1) & m) + 1]
    end
    # 4-point, 3rd-order Hermite
    c0 = x0
    c1 = 0.5 * (x1 - xm1)
    c2 = xm1 - 2.5x0 + 2x1 - 0.5x2
    c3 = 0.5 * (x2 - xm1) + 1.5 * (x0 - x1)
    return ((c3 * f + c2) * f + c1) * f + c0
end

"Read an integer delay (no interpolation)."
@inline function read_int(d::DelayLine, delay::Int)
    @inbounds return d.buf[((d.w - 1 - delay - 1) & d.mask) + 1]
end

reset!(d::DelayLine) = (fill!(d.buf, 0.0); d.w = 1; d)
