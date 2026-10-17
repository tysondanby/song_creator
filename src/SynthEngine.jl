module SynthEngine

using WAV

export Harmonic, Oscillator, Envelope, Instrument, Note, Phrase, Modulation, Composition, Song, TempoTrack, TempoChange, ScorePhrase, ScoreNote, ScoreComposition, translate, AbstractScoreElement
export compile_song, render, beat_to_sec

# --- Abstract Types ---
abstract type AbstractWaveform end
abstract type AbstractInstrument end
abstract type AbstractModulation end
abstract type AbstractMusicalElement end
abstract type AbstractScoreElement end

# --- Core Components ---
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
    decay_time::Float64
end

struct Instrument <: AbstractInstrument
    name::String
    oscillator::Oscillator
    envelope::Envelope
    is_percussion::Bool
end

# --- Musical Elements ---
struct Note <: AbstractMusicalElement
    instrument::Instrument
    midi::Float64      # <-- Changed to MIDI
    duration::Float64 
    dynamic::Float64  
end

struct Phrase <: AbstractMusicalElement
    instrument::Instrument
    sequence::Vector{Tuple{Float64, Note}}
end

struct Modulation <: AbstractModulation
    target::Symbol
    transform::Function
end

struct Composition <: AbstractMusicalElement
    elements::Vector{Tuple{Float64, AbstractMusicalElement}}
    modulations::Vector{Modulation}
end

const Song = Composition

# --- Rendering Engine ---

# 1. Render a single Note
function render(note::Note, sr::Int; mod_dict=Dict{Symbol, Function}())
    inst = note.instrument
    env = inst.envelope
    
    actual_duration = note.duration
    if inst.is_percussion
        max_perc_dur = env.attack_time + env.decay_time
        actual_duration = min(note.duration, max_perc_dur)
    end
    
    N = floor(Int, actual_duration * sr)
    if N == 0 return Float64[] end
    t_arr = range(0, stop=actual_duration, length=N)
    audio = zeros(Float64, N)
    
    dyn_mod = get(mod_dict, :dynamic, t -> 1.0)
    freq_mod = get(mod_dict, :freq, t -> 1.0)
    
    # MIDI to Frequency conversion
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
        
        env_mult = 1.0
        if t < env.attack_time
            env_mult = t / env.attack_time
        elseif t > actual_duration - env.decay_time
            time_in_decay = t - (actual_duration - env.decay_time)
            env_mult = max(0.0, 1.0 - (time_in_decay / env.decay_time))
        end
        audio[i] = sample * env_mult * current_dyn
    end
    
    return audio
end

# 2. Render a Phrase
function render(phrase::Phrase, sr::Int; mod_dict=Dict{Symbol, Function}())
    if isempty(phrase.sequence) return Float64[] end
    seq = sort(phrase.sequence, by = x -> x[1])
    
    last_start, last_note = seq[end]
    total_duration = last_start + last_note.duration
    total_samples = ceil(Int, total_duration * sr)
    phrase_audio = zeros(Float64, total_samples)
    
    for i in 1:length(seq)
        start_t, note = seq[i]
        actual_dur = note.duration
        
        if i < length(seq)
            next_start = seq[i+1][1]
            if start_t + actual_dur > next_start
                actual_dur = next_start - start_t
            end
        end
        
        trunc_note = Note(note.instrument, note.midi, actual_dur, note.dynamic)
        note_audio = render(trunc_note, sr; mod_dict=mod_dict)
        
        start_idx = max(1, floor(Int, start_t * sr) + 1)
        end_idx = start_idx + length(note_audio) - 1
        phrase_audio[start_idx:end_idx] .= note_audio
    end
    
    return phrase_audio
end

# 3. Render a Composition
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
    
    return comp_audio
end

# --- Exporter ---
function compile_song(song::Song, filename::String; sample_rate=44100)
    println("Compiling song...")
    audio_data = render(song, sample_rate)
    peak = maximum(abs.(audio_data))
    if peak > 0 audio_data ./= peak end
    wavwrite(audio_data, filename, Fs=sample_rate)
    println("Saved to $filename")
end

# --- Score & Tempo Layer ---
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
    midi::Float64      # <-- Changed to MIDI
    duration_beats::Float64 
    dynamic::Float64  
end

struct ScorePhrase <: AbstractScoreElement
    instrument::Instrument
    sequence::Vector{Tuple{Float64, ScoreNote}}
end

struct ScoreComposition <: AbstractScoreElement
    elements::Vector{Tuple{Float64, AbstractScoreElement}}
    modulations::Vector{Modulation}
end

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
    return Phrase(phrase.instrument, time_sequence)
end

function translate(comp::ScoreComposition, track::TempoTrack, comp_start_beat::Float64=0.0)
    time_elements = Tuple{Float64, AbstractMusicalElement}[]
    for (el_start_beat, element) in comp.elements
        absolute_beat = comp_start_beat + el_start_beat
        comp_start_sec = beat_to_sec(comp_start_beat, track)
        el_start_sec = beat_to_sec(absolute_beat, track) - comp_start_sec
        push!(time_elements, (el_start_sec, translate(element, track, absolute_beat)))
    end
    return Composition(time_elements, comp.modulations)
end

end # module