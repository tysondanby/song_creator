# resources/instruments.jl

# =====================================================================
# --- 1. Waveforms & Effects ---
# =====================================================================
# =====================================================================
# --- 1. Waveforms & Effects ---
# =====================================================================
sine_wave(t, freq) = sin(2π * freq * t)
square_wave(t, freq) = sign(sin(2π * freq * t))

# PHASE SHIFTED: These are mathematically locked to begin at exactly 0.0 amplitude
triangle_wave(t, freq) = 2.0 * abs(2.0 * ((t * freq + 0.25) - floor(t * freq + 0.75))) - 1.0
sawtooth_wave(t, freq) = 2.0 * ((t * freq + 0.5) - floor(t * freq + 0.5)) - 1.0
noise_wave(t, freq) = 0.0 

analog_drive(x, drive) = tanh(x * drive) / tanh(drive)

function heavy_chug_wave(t, freq)
    raw = sawtooth_wave(t, freq * 0.5) * 0.5 + 
          sawtooth_wave(t, freq) * 0.8 + 
          sawtooth_wave(t, freq * 1.4983) * 0.6
    return analog_drive(raw, 5.0) 
end

function gritty_clean_wave(t, freq)
    raw = triangle_wave(t, freq) * 0.7 + sawtooth_wave(t, freq) * 0.3
    return analog_drive(raw, 2.0)
end


# =====================================================================
# --- 2. Melodic Instruments ---
# =====================================================================
piano = Instrument("Piano", Oscillator(sine_wave, [Harmonic(2.0, 0.5), Harmonic(3.0, 0.25), Harmonic(4.0, 0.1)], 0.02), Envelope(0.02, 0.15), false)
organ = Instrument("Organ", Oscillator(sine_wave, [Harmonic(2.0, 0.8), Harmonic(3.0, 0.6), Harmonic(4.0, 0.4)], 0.0), Envelope(0.05, 0.05), false)
acoustic_guitar = Instrument("Acoustic Guitar", Oscillator(sawtooth_wave, [Harmonic(2.0, 0.4), Harmonic(3.0, 0.1)], 0.05), Envelope(0.015, 0.15), false)

# Guitars (Default 1.0 Volume)
electric_guitar = Instrument("Electric Guitar (Clean)", Oscillator(gritty_clean_wave, [Harmonic(2.0, 0.3)], 0.02), Envelope(0.01, 0.1), false)
distorted_guitar = Instrument("Electric Guitar (Distorted)", Oscillator(heavy_chug_wave, [Harmonic(2.0, 0.2)], 0.1), Envelope(0.02, 0.1), false)

violin = Instrument("Violin", Oscillator(sawtooth_wave, [Harmonic(2.0, 0.6), Harmonic(3.0, 0.3)], 0.03), Envelope(0.15, 0.2), false)
cello = Instrument("Cello", Oscillator(sawtooth_wave, [Harmonic(2.0, 0.8), Harmonic(3.0, 0.4)], 0.04), Envelope(0.2, 0.2), false)
trumpet = Instrument("Trumpet", Oscillator(sawtooth_wave, [Harmonic(2.0, 0.9), Harmonic(3.0, 0.7)], 0.0), Envelope(0.08, 0.1), false)
tuba = Instrument("Tuba", Oscillator(triangle_wave, [Harmonic(2.0, 0.6)], 0.02), Envelope(0.15, 0.1), false)
flute = Instrument("Flute", Oscillator(sine_wave, [Harmonic(2.0, 0.1)], 0.08), Envelope(0.1, 0.1), false)
bells = Instrument("Bells", Oscillator(sine_wave, [Harmonic(2.76, 0.4), Harmonic(3.52, 0.2)], 0.0), Envelope(0.01, 0.3), false)

synth_lead = Instrument("Synth Lead", Oscillator(sine_wave, [Harmonic(2.0, 0.4), Harmonic(3.0, 0.2)], 0.0), Envelope(0.05, 0.1), false)
synth_pad = Instrument("Synth Pad", Oscillator(triangle_wave, [Harmonic(2.0, 0.2)], 0.0), Envelope(0.8, 0.8), false)

# MIXER: Turned Bass down globally to 40% (0.4)
synth_bass = Instrument("Synth Bass", Oscillator(square_wave, [Harmonic(0.5, 0.5)], 0.0), Envelope(0.05, 0.1), false, 0.4)

# =====================================================================
# --- 3. Rock Drumset ---
# MIXER: Tamed the global drumkit volumes 
# =====================================================================
kick_drum = Instrument("Kick Drum", Oscillator(sine_wave, [Harmonic(2.0, 0.2)], 0.05), Envelope(0.01, 0.2), true, 0.6)
snare_drum = Instrument("Snare Drum", Oscillator(noise_wave, [], 0.4), Envelope(0.01, 0.18), true, 0.5)
hihat_closed = Instrument("Hi-Hat (Closed)", Oscillator(noise_wave, [], 0.15), Envelope(0.005, 0.04), true, 0.4)
hihat_open   = Instrument("Hi-Hat (Open)", Oscillator(noise_wave, [], 0.25), Envelope(0.01, 0.3), true, 0.4)
crash_cymbal = Instrument("Crash Cymbal", Oscillator(noise_wave, [], 0.35), Envelope(0.01, 1.5), true, 0.5)
ride_cymbal  = Instrument("Ride Cymbal", Oscillator(sine_wave, [Harmonic(2.4, 0.5)], 0.15), Envelope(0.01, 1.2), true, 0.5)
tom_high  = Instrument("High Tom", Oscillator(sine_wave, [Harmonic(2.0, 0.3)], 0.05), Envelope(0.02, 0.25), true, 0.5)
tom_floor = Instrument("Floor Tom", Oscillator(sine_wave, [Harmonic(2.0, 0.4)], 0.08), Envelope(0.02, 0.4), true, 0.5)