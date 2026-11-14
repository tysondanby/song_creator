# julia --project=gui gui/test_projectdir.jl
using Test, SynthEngine
const SE = SynthEngine
include(joinpath(@__DIR__, "projectdir.jl"))
using .ProjectDir

ex(kind, id) = SE.load_element(joinpath(@__DIR__, "..", "examples", "elements", SE.KIND_DIRS[kind], id * ".json"))

@testset "ProjectDir" begin
    mktempdir() do tmp
        root = joinpath(tmp, "proj")
        @test_throws ArgumentError open_folder(root)                       # needs create
        pf = open_folder(root; create=true, name="Test")
        @test pf.name == "Test" && isfile(joinpath(root, MANIFEST)) && isdir(joinpath(root, "rhythms"))
        @test open_folder(root).name == "Test"                             # reopen
        @test isempty(scan_library!(pf))

        r = ex("rhythm", "rhythm-groove"); p = ex("phrase", "phrase-riff")
        @test save_new_element!(pf, r; name="My Groove!") == "rhythms/my-groove.json"
        @test save_new_element!(pf, p) == "phrases/bass-riff.json"
        # same id again → fresh id, unique file
        rel2 = save_new_element!(pf, r; name="My Groove!")
        @test rel2 == "rhythms/my-groove-2.json"
        @test length(scan_library!(pf)) == 3
        @test get_element(pf, "phrase-riff")["name"] == "Bass riff"

        # composites need their references
        v = ex("verse", "verse-1")
        @test_throws ArgumentError save_new_element!(pf, v)
        save_new_element!(pf, ex("harmony", "harmony-pad"))
        save_new_element!(pf, v)
        saved = get_element(pf, "verse-1")
        @test all(haskey(l, "content_hash") for l in saved["body"]["layers"])
        @test used_by(pf, "phrase-riff") == ["verse-1"]
        @test_throws ArgumentError delete_element!(pf, "phrase-riff")        # referenced
        @test rename_element!(pf, "phrase-riff", "Bass v2")["name"] == "Bass v2"
        @test get_element(pf, "verse-1") !== nothing                         # id stable

        # embed: copies references inline
        save_new_element!(pf, ex("verse", "verse-1"); name="Embedded verse", embed=true)
        e = [x for x in scan_library!(pf) if x["name"] == "Embedded verse"][1]
        @test all(haskey(l, "embedded") for l in get_element(pf, e["id"])["body"]["layers"])

        # import
        other = open_folder(joinpath(tmp, "other"); create=true)
        txt = read(joinpath(@__DIR__, "..", "examples", "elements", "phrases", "phrase-riff.json"), String)
        id = import_element!(other, txt)
        @test id == "phrase-riff" && startswith(get(other.index, id, ""), "imports/")
        @test import_element!(other, txt) == id                              # identical → no duplicate
        @test length(scan_library!(other)) == 1
        @test_throws ArgumentError import_element!(other, "{\"format\":\"x\"}")
        @test_throws ArgumentError import_element!(other, "not json")

        # traversal & slugs
        @test_throws ArgumentError safe_path(pf, "../etc/passwd")
        @test_throws ArgumentError safe_path(pf, "/etc/passwd")
        @test_throws ArgumentError safe_path(pf, "rhythms/../../x")
        @test safe_path(pf, "rhythms/a.json") == joinpath(root, "rhythms", "a.json")
        @test slugify("../../Evil Name?!") == "evil-name" && slugify("???") == "untitled"

        # delete (forced removes dangling refs' target)
        @test_throws KeyError delete_element!(pf, "nope")
        @test "verse-1" in delete_element!(pf, "phrase-riff"; force=true)

        # folder browser
        ld = list_dir(tmp)
        @test "proj" in ld["dirs"] && !ld["is_project"] && list_dir(root)["is_project"]
        @test_throws ArgumentError list_dir(joinpath(tmp, "nope"))
    end
    withenv("XDG_CONFIG_HOME" => mktempdir()) do
        s = load_settings(); @test s["provider"] == "claude_cli" && s["n_outputs"] == 3
        s["n_outputs"] = 5; s["junk"] = 1; save_settings(s)
        @test load_settings()["n_outputs"] == 5 && !haskey(load_settings(), "junk")
    end
end
