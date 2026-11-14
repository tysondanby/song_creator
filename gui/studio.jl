# gui/studio.jl — Song Studio entry point (used by launcher/SongStudio.sh).
#
#   julia --project=gui -t auto gui/studio.jl [--port=8765] [--no-browser] [--idle-minutes=30]
#
# Starts the local server on the first free port from 8765, opens the browser on the Create page,
# exits on “Quit” in the GUI or after `--idle-minutes` without any request (0 disables).
using Sockets
include(joinpath(@__DIR__, "server.jl"))

function free_port(start::Integer)
    for p in start:start+50
        try
            close(listen(IPv4("127.0.0.1"), p))
            return p
        catch
        end
    end
    error("no free port found near $start")
end

arg(name, default) = (m = match(Regex("--$name=(\\d+)"), join(ARGS, " ")); m === nothing ? default : parse(Int, m.captures[1]))

function main()
    port = free_port(arg("port", 8765))
    idle = arg("idle-minutes", 30)
    server = start(; port=port)
    url = "http://127.0.0.1:$port/create.html"
    println("Song Studio is running at $url")
    println("Close this window or press Ctrl+C to stop it (or use Quit in the app).")
    @async warmup()
    if !("--no-browser" in ARGS)
        try
            run(`xdg-open $url`; wait=false)
        catch
            println("Open $url in your browser.")
        end
    end
    if idle > 0
        @async while true
            sleep(30)
            if time() - LAST_REQUEST[] > 60idle
                println("No activity for $idle minutes — shutting down.")
                exit(0)
            end
        end
    end
    try
        wait(server)
    catch e
        e isa InterruptException || rethrow()
    end
end

if abspath(PROGRAM_FILE) == (@__FILE__)
    main()
end
