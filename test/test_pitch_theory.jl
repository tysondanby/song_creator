@testset "Pitch & theory" begin
    @test to_midi(:C4) == 60
    @test to_midi("A4") == 69
    @test to_midi(:Bb4) == 70
    @test to_midi("F#2") == 42
    @test to_midi(:Fs2) == 42
    @test to_midi("E3") == 52
    @test to_midi("C4+50c") ≈ 60.5
    @test to_midi("A4-25c") ≈ 68.75
    @test to_midi(52) == 52.0
    @test to_midi(70.5) == 70.5
    @test_throws ArgumentError to_midi("H2")
    @test midi_to_hz(69) ≈ 440.0
    @test midi_to_hz(:A3) ≈ 220.0
    @test hz_to_midi(880.0) ≈ 81.0
    @test midi_to_name(70) == "Bb4"
    @test midi_to_name(60.25) == "C4+25c"
    # note names are accepted by Note/ScoreNote everywhere
    @test Note(:E3, 1.0, 0.8).midi == 52
    @test ScoreNote("Bb4", 1.0).midi == 70

    @test scale_notes(:C4, :major) == [60, 62, 64, 65, 67, 69, 71, 72]
    @test chord(:A3, :minor) == [57, 60, 64]
    @test chord(:C4, :major; inversion=1) == [64, 67, 72]
    # apply_mood: E-rooted minor riff → Lydian (3→4, 5→6, 8→9, 10→11)
    riff = [(0.0, 52, 0.5), (1.0, 55, 0.5), (2.0, 57, 0.5), (3.0, 62, 1.0)]
    @test [n[2] for n in apply_mood(riff, :ethereal)] == [52, 56, 58, 63]
    @test [n[2] for n in apply_mood(riff, :melancholy)] == [52, 55, 57, 62]
    @test apply_mood([(0.0, :E3, 1.0)], :fanfare)[1][2] == 52   # names accepted
end
