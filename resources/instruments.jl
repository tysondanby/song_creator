# resources/instruments.jl

# =====================================================================
# --- 1. Waveforms ---
# =====================================================================
sine_wave(t, freq) = sin(2π * freq * t)
square_wave(t, freq) = sign(sin(2π * freq * t))
triangle_wave(t, freq) = 2.0 * abs(2.0 * (t * freq - floor(0.5 + t * freq))) - 1.0
sawtooth_wave(t, freq) = 2.0 * (t * freq - floor(0.5 + t * freq))
noise_wave(t, freq) = 0.0 

# =====================================================================
# --- 2. Melodic Instruments ---
# Fixed Envelopes: Shortened the decay/release tails so fast riff notes 
# sustain at 100% volume instead of fading out prematurely!
# =====================================================================

piano = Instrument(
    "Piano",
    Oscillator(sine_wave, [Harmonic(2.0, 0.5), Harmonic(3.0, 0.25), Harmonic(4.0, 0.1)], 0.02),
    Envelope(0.02, 0.15), # Fixed tail
    false
)

organ = Instrument(
    "Organ",
    Oscillator(sine_wave, [Harmonic(2.0, 0.8), Harmonic(3.0, 0.6), Harmonic(4.0, 0.4)], 0.0),
    Envelope(0.05, 0.05),
    false
)

acoustic_guitar = Instrument(
    "Acoustic Guitar",
    Oscillator(sawtooth_wave, [Harmonic(2.0, 0.4), Harmonic(3.0, 0.1)], 0.05),
    Envelope(0.015, 0.15), # Fixed tail
    false
)

electric_guitar = Instrument(
    "Electric Guitar (Clean)",
    Oscillator(triangle_wave, [Harmonic(2.0, 0.5), Harmonic(3.0, 0.2)], 0.01),
    Envelope(0.02, 0.1), # Fixed tail (will be MUCH louder on fast notes)
    false
)

distorted_guitar = Instrument(
    "Electric Guitar (Distorted)",
    Oscillator(square_wave, [Harmonic(2.0, 0.8), Harmonic(3.0, 0.6), Harmonic(4.0, 0.5)], 0.1),
    Envelope(0.05, 0.1), # Fixed tail
    false
)

violin = Instrument("Violin", Oscillator(sawtooth_wave, [Harmonic(2.0, 0.6), Harmonic(3.0, 0.3)], 0.03), Envelope(0.15, 0.2), false)
cello = Instrument("Cello", Oscillator(sawtooth_wave, [Harmonic(2.0, 0.8), Harmonic(3.0, 0.4)], 0.04), Envelope(0.2, 0.2), false)
trumpet = Instrument("Trumpet", Oscillator(sawtooth_wave, [Harmonic(2.0, 0.9), Harmonic(3.0, 0.7)], 0.0), Envelope(0.08, 0.1), false)
tuba = Instrument("Tuba", Oscillator(triangle_wave, [Harmonic(2.0, 0.6)], 0.02), Envelope(0.15, 0.1), false)
flute = Instrument("Flute", Oscillator(sine_wave, [Harmonic(2.0, 0.1)], 0.08), Envelope(0.1, 0.1), false)
bells = Instrument("Bells", Oscillator(sine_wave, [Harmonic(2.76, 0.4), Harmonic(3.52, 0.2)], 0.0), Envelope(0.01, 0.3), false)

synth_lead = Instrument("Synth Lead", Oscillator(sine_wave, [Harmonic(2.0, 0.4), Harmonic(3.0, 0.2)], 0.0), Envelope(0.05, 0.1), false)
synth_bass = Instrument("Synth Bass", Oscillator(square_wave, [Harmonic(0.5, 0.5)], 0.0), Envelope(0.05, 0.1), false)

# Pads get to keep their long tails since they play whole notes
synth_pad = Instrument("Synth Pad", Oscillator(triangle_wave, [Harmonic(2.0, 0.2)], 0.0), Envelope(0.8, 0.8), false)

# =====================================================================
# --- 3. Rock Drumset ---
# Fixed Base Amplitudes: Drastically lowered noise_amp to prevent
# normalization from crushing the master volume.
# =====================================================================

kick_drum = Instrument(
    "Kick Drum",
    Oscillator(sine_wave, [Harmonic(2.0, 0.2)], 0.05), # Reduced click
    Envelope(0.01, 0.2), 
    true
)

snare_drum = Instrument(
    "Snare Drum",
    Oscillator(noise_wave, [], 0.4), # Was 1.5! Lowered to sit in mix
    Envelope(0.01, 0.18), 
    true
)

hihat_closed = Instrument("Hi-Hat (Closed)", Oscillator(noise_wave, [], 0.15), Envelope(0.005, 0.04), true)
hihat_open   = Instrument("Hi-Hat (Open)", Oscillator(noise_wave, [], 0.25), Envelope(0.01, 0.3), true)
crash_cymbal = Instrument("Crash Cymbal", Oscillator(noise_wave, [], 0.35), Envelope(0.01, 1.5), true)
ride_cymbal  = Instrument("Ride Cymbal", Oscillator(sine_wave, [Harmonic(2.4, 0.5)], 0.15), Envelope(0.01, 1.2), true)

tom_high  = Instrument("High Tom", Oscillator(sine_wave, [Harmonic(2.0, 0.3)], 0.05), Envelope(0.02, 0.25), true)
tom_floor = Instrument("Floor Tom", Oscillator(sine_wave, [Harmonic(2.0, 0.4)], 0.08), Envelope(0.02, 0.4), true)