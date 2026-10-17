# src/SynthEngine.jl

module SynthEngine

using WAV

export Harmonic, Oscillator, Envelope, Instrument, Note, Phrase, Modulation, Composition, Song, TempoTrack, TempoChange, ScorePhrase, ScoreNote, ScoreComposition, translate, AbstractScoreElement
export compile_song, render, beat_to_sec

abstract type AbstractWaveform end
abstract type AbstractInstrument end
abstract type AbstractModulation end
abstract type AbstractMusicalElement end
abstract type AbstractScoreElement end

struct Harmonic
    ratio::Float64
    amplitude::Float64
end

struct Oscillator <: AbstractWaveform
    wave_func::Function
    harmonics::Vector{Harmonic}
    noise_amp::Float64
end

struct Envelope
    attack_time::Float64
    decay_time::Float64 # Now acts as a true "Release" tail
end

struct Instrument <: AbstractInstrument
    name::String
    oscillator::Oscillator
    envelope::Envelope
    is_percussion::Bool
    volume::Float64 

    function Instrument(name::String, osc::Oscillator, env::Envelope, is_perc::Bool, user_vol::Float64=1.0)
        test_freq = is_perc ? 100.0 : 440.0
        sr = 44100
        N = floor(Int, 0.1 * sr)
        t_arr = range(0, stop=0.1, length=N)
        
        sum_sq = 0.0
        for t in t_arr
            val = osc.wave_func(t, test_freq)
            for h in osc.harmonics
                val += h.amplitude * osc.wave_func(t, test_freq * h.ratio)
            end
            if osc.noise_amp > 0
                val += (rand() * 2.0 - 1.0) * osc.noise_amp
            end
            sum_sq += val^2
        end
        
        rms = sqrt(sum_sq / N)
        target_rms = 0.2
        compensation = rms > 0 ? (target_rms / rms) : 1.0
        new(name, osc, env, is_perc, user_vol * compensation)
    end
end

struct Note <: AbstractMusicalElement
    instrument::Instrument
    midi::Float64      
    duration::Float64 
    dynamic::Float64  
end

struct Phrase <: AbstractMusicalElement
    instrument::Instrument
    sequence::Vector{Tuple{Float64, Note}}
    volume::Float64
end
Phrase(i, s) = Phrase(i, s, 1.0)

struct Modulation <: AbstractModulation
    target::Symbol
    transform::Function
end

struct Composition <: AbstractMusicalElement
    elements::Vector{Tuple{Float64, AbstractMusicalElement}}
    modulations::Vector{Modulation}
    volume::Float64
end
Composition(e, m) = Composition(e, m, 1.0)

const Song = Composition

# --- True Synth Rendering Engine ---
function render(note::Note, sr::Int; mod_dict=Dict{Symbol, Function}())
    inst = note.instrument
    env = inst.envelope
    
    # NEW: True Gate + Release Model
    if inst.is_percussion
        gate_time = env.attack_time
        total_duration = env.attack_time + env.decay_time
    else
        gate_time = note.duration
        total_duration = gate_time + env.decay_time # Buffer allows the release tail to ring out
    end
    
    N = floor(Int, total_duration * sr)
    if N == 0 return Float64[] end
    t_arr = range(0, stop=total_duration, length=N)
    audio = zeros(Float64, N)
    
    dyn_mod = get(mod_dict, :dynamic, t -> 1.0)
    freq_mod = get(mod_dict, :freq, t -> 1.0)
    base_freq = 440.0 * (2.0 ^ ((note.midi - 69.0) / 12.0))
    
    for (i, t) in enumerate(t_arr)
        current_freq = base_freq * freq_mod(t)
        current_dyn = note.dynamic * dyn_mod(t)
        
        sample = inst.oscillator.wave_func(t, current_freq)
        for h in inst.oscillator.harmonics
            sample += h.amplitude * inst.oscillator.wave_func(t, current_freq * h.ratio)
        end
        if inst.oscillator.noise_amp > 0
            sample += (rand() * 2.0 - 1.0) * inst.oscillator.noise_amp
        end
        
        # Proper ADSR State Machine
        env_mult = 0.0
        if inst.is_percussion
            if t <= env.attack_time
                env_mult = env.attack_time > 0 ? t / env.attack_time : 1.0
            else
                time_in_release = t - env.attack_time
                env_mult = max(0.0, 1.0 - (time_in_release / env.decay_time))
            end
        else
            if t <= gate_time
                # Attack phase and Sustain phase (Stays at 100% volume!)
                if t < env.attack_time
                    env_mult = env.attack_time > 0 ? t / env.attack_time : 1.0
                else
                    env_mult = 1.0
                end
            else
                # Release phase: Gracefully fade out ONLY after the gate closes
                release_start_vol = gate_time < env.attack_time ? (gate_time / env.attack_time) : 1.0
                time_in_release = t - gate_time
                env_mult = max(0.0, release_start_vol * (1.0 - (time_in_release / env.decay_time)))
            end
        end
        
        audio[i] = sample * env_mult * current_dyn
    end
    
    return audio .* inst.volume 
end

function render(phrase::Phrase, sr::Int; mod_dict=Dict{Symbol, Function}())
    if isempty(phrase.sequence) return Float64[] end
    seq = sort(phrase.sequence, by = x -> x[1])
    
    # Safely size the phrase buffer to accommodate the final note's release tail
    total_duration = 0.0
    for (st, n) in seq
        gate = n.instrument.is_percussion ? n.instrument.envelope.attack_time : n.duration
        
        # Calculate monophonic cutoff for buffer sizing
        idx = findfirst(x -> x == (st, n), seq)
        if !n.instrument.is_percussion && idx < length(seq)
            next_start = seq[idx+1][1]
            if st + gate > next_start
                gate = next_start - st
            end
        end
        dur = gate + n.instrument.envelope.decay_time
        total_duration = max(total_duration, st + dur)
    end
    
    total_samples = ceil(Int, total_duration * sr)
    phrase_audio = zeros(Float64, total_samples)
    
    for i in 1:length(seq)
        start_t, note = seq[i]
        gate_time = note.duration
        
        # Monophonic Cutoff (Triggers the Release tail early)
        if i < length(seq)
            next_start = seq[i+1][1]
            if start_t + gate_time > next_start
                gate_time = next_start - start_t
            end
        end
        
        trunc_note = Note(note.instrument, note.midi, gate_time, note.dynamic)
        note_audio = render(trunc_note, sr; mod_dict=mod_dict)
        
        start_idx = max(1, floor(Int, start_t * sr) + 1)
        end_idx = start_idx + length(note_audio) - 1
        
        # Mixing instead of overwriting allows the release tail of Note 1 
        # to smoothly crossfade into the attack of Note 2!
        phrase_audio[start_idx:end_idx] .+= note_audio
    end
    
    return phrase_audio .* phrase.volume
end

function render(comp::Composition, sr::Int; mod_dict=Dict{Symbol, Function}())
    if isempty(comp.elements) return Float64[] end
    
    current_mods = copy(mod_dict)
    for mod in comp.modulations
        if haskey(current_mods, mod.target)
            old_mod = current_mods[mod.target]
            current_mods[mod.target] = t -> old_mod(t) * mod.transform(t)
        else
            current_mods[mod.target] = mod.transform
        end
    end
    
    max_duration = 0.0
    rendered_elements = []
    
    for (start_t, element) in comp.elements
        el_audio = render(element, sr; mod_dict=current_mods)
        el_dur = length(el_audio) / sr
        push!(rendered_elements, (start_t, el_audio))
        max_duration = max(max_duration, start_t + el_dur)
    end
    
    total_samples = ceil(Int, max_duration * sr)
    comp_audio = zeros(Float64, total_samples)
    
    for (start_t, audio) in rendered_elements
        start_idx = max(1, floor(Int, start_t * sr) + 1)
        end_idx = start_idx + length(audio) - 1
        comp_audio[start_idx:end_idx] .+= audio
    end
    
    return comp_audio .* comp.volume
end

function compile_song(song::Song, filename::String; sample_rate=44100)
    println("Compiling song...")
    audio_data = render(song, sample_rate)
    
    master_gain = 1.2
    audio_data .= tanh.(audio_data .* master_gain)
    
    wavwrite(audio_data, filename, Fs=sample_rate)
    println("Saved to $filename")
end

struct TempoChange
    beat::Float64
    bpm::Float64
end

struct TempoTrack
    changes::Vector{TempoChange}
end

function beat_to_sec(target_beat::Float64, track::TempoTrack)
    changes = sort(track.changes, by = x -> x.beat)
    sec = 0.0
    current_beat = 0.0
    current_bpm = isempty(changes) || changes[1].beat > 0.0 ? 120.0 : changes[1].bpm
    
    for change in changes
        if change.beat > target_beat break end
        delta_beats = change.beat - current_beat
        if delta_beats > 0 sec += delta_beats * (60.0 / current_bpm) end
        current_beat = change.beat
        current_bpm = change.bpm
    end
    
    if target_beat > current_beat
        sec += (target_beat - current_beat) * (60.0 / current_bpm)
    end
    return sec
end

struct ScoreNote <: AbstractScoreElement
    instrument::Instrument
    midi::Float64      
    duration_beats::Float64 
    dynamic::Float64  
end

struct ScorePhrase <: AbstractScoreElement
    instrument::Instrument
    sequence::Vector{Tuple{Float64, ScoreNote}}
    volume::Float64 
end
ScorePhrase(i, s) = ScorePhrase(i, s, 1.0)

struct ScoreComposition <: AbstractScoreElement
    elements::Vector{Tuple{Float64, AbstractScoreElement}}
    modulations::Vector{Modulation}
    volume::Float64 
end
ScoreComposition(e, m) = ScoreComposition(e, m, 1.0)

function translate(note::ScoreNote, track::TempoTrack, start_beat::Float64)
    start_sec = beat_to_sec(start_beat, track)
    end_sec = beat_to_sec(start_beat + note.duration_beats, track)
    return Note(note.instrument, note.midi, end_sec - start_sec, note.dynamic)
end

function translate(phrase::ScorePhrase, track::TempoTrack, phrase_start_beat::Float64)
    time_sequence = Tuple{Float64, Note}[]
    for (note_start_beat, note) in phrase.sequence
        absolute_beat = phrase_start_beat + note_start_beat
        phrase_start_sec = beat_to_sec(phrase_start_beat, track)
        note_start_sec = beat_to_sec(absolute_beat, track) - phrase_start_sec
        push!(time_sequence, (note_start_sec, translate(note, track, absolute_beat)))
    end
    return Phrase(phrase.instrument, time_sequence, phrase.volume) 
end

function translate(comp::ScoreComposition, track::TempoTrack, comp_start_beat::Float64=0.0)
    time_elements = Tuple{Float64, AbstractMusicalElement}[]
    for (el_start_beat, element) in comp.elements
        absolute_beat = comp_start_beat + el_start_beat
        comp_start_sec = beat_to_sec(comp_start_beat, track)
        el_start_sec = beat_to_sec(absolute_beat, track) - comp_start_sec
        push!(time_elements, (el_start_sec, translate(element, track, absolute_beat)))
    end
    return Composition(time_elements, comp.modulations, comp.volume) 
end

end # module