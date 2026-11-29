// Decode-only benchmark for the Apache-2.0 reference codec.
// Measures the thing that actually decides whether a GPU is needed:
// milliseconds of CPU per frame, and how it scales across cores.
//
//   ./bench <file.mcraw> [frames] [threads]
#include <motioncam/Decoder.hpp>

#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <thread>
#include <vector>

using Clock = std::chrono::steady_clock;

static double msSince(Clock::time_point t0) {
    return std::chrono::duration<double, std::milli>(Clock::now() - t0).count();
}

int main(int argc, char** argv) {
    if (argc < 2) {
        std::fprintf(stderr, "usage: %s <file.mcraw> [frames] [threads]\n", argv[0]);
        return 2;
    }
    const std::string path = argv[1];
    const int maxFrames = argc > 2 ? std::atoi(argv[2]) : 48;
    const unsigned hw = std::thread::hardware_concurrency();
    const int threads = argc > 3 ? std::atoi(argv[3]) : (int)hw;

    // Index once to learn the frame list (cheap: header + EOF index only).
    std::vector<motioncam::Timestamp> frames;
    {
        motioncam::Decoder probe(path);
        frames = probe.getFrames();
        const auto& md = probe.getContainerMetadata();
        std::printf("clip: %s\n", path.c_str());
        std::printf("frames: %zu   worker threads: %d   hw threads: %u\n", frames.size(), threads, hw);
        if (md.contains("numSegments")) std::printf("numSegments: %d\n", md["numSegments"].get<int>());
    }
    if (frames.empty()) { std::fprintf(stderr, "no frames\n"); return 1; }

    const int n = std::min<int>((int)frames.size(), maxFrames);

    // ---- single-threaded, decode only (no DNG write, no demosaic) ----
    {
        motioncam::Decoder dec(path);
        std::vector<uint8_t> pixels;
        nlohmann::json meta;

        // warm one frame so the first-touch costs don't land in the average
        dec.loadFrame(frames[0], pixels, meta);

        const auto t0 = Clock::now();
        for (int i = 0; i < n; ++i) {
            const auto ts = frames[(size_t)i * frames.size() / n];
            dec.loadFrame(ts, pixels, meta);
        }
        const double total = msSince(t0);
        std::printf("single-thread  : %7.1f ms/frame   %6.2f fps   (%d frames, %.0f ms)\n",
                    total / n, 1000.0 * n / total, n, total);
    }

    // ---- multi-threaded, one Decoder per thread ----
    {
        std::atomic<int> next{0};
        std::atomic<int> done{0};
        std::vector<double> perThreadMs(threads, 0.0);
        std::vector<int> perThreadCount(threads, 0);

        const auto t0 = Clock::now();
        std::vector<std::thread> pool;
        for (int t = 0; t < threads; ++t) {
            pool.emplace_back([&, t] {
                try {
                    motioncam::Decoder dec(path);
                    std::vector<uint8_t> pixels;
                    nlohmann::json meta;
                    const auto s = Clock::now();
                    for (;;) {
                        const int i = next.fetch_add(1);
                        if (i >= n) break;
                        const auto ts = frames[(size_t)i * frames.size() / n];
                        dec.loadFrame(ts, pixels, meta);
                        perThreadMs[t] += 0.0; // per-frame timing below
                        perThreadCount[t] += 1;
                        done.fetch_add(1);
                    }
                    perThreadMs[t] = msSince(s);
                } catch (const std::exception& e) {
                    std::fprintf(stderr, "worker %d: %s\n", t, e.what());
                }
            });
        }
        for (auto& th : pool) th.join();
        const double wall = msSince(t0);
        const int got = done.load();

        std::printf("multi-thread   : %7.1f ms/frame   %6.2f fps   (%d frames, %.0f ms wall, %d threads)\n",
                    wall / std::max(1, got), 1000.0 * got / wall, got, wall, threads);
    }
    return 0;
}
