// Dump frames from an .mcraw as 16-bit PPM, with a 2x2 superpixel demosaic and white balance.
// Deliberately minimal: this exists to get honest stills for mockups, not to be a render pipeline.
//
//   ./dumpframes FILE.mcraw OUT_PREFIX COUNT
//
#include <motioncam/Decoder.hpp>

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

struct Cfa {
    int cell[2][2]; // 0=R 1=G 2=B
};

static Cfa parseCfa(const std::string& s) {
    // DNG-style 2x2 tile read left-to-right, top-to-bottom.
    Cfa c{};
    auto idx = [](char ch) { return ch == 'r' ? 0 : ch == 'g' ? 1 : 2; };
    if (s.size() != 4) return Cfa{{{0, 1}, {1, 2}}}; // assume rggb
    c.cell[0][0] = idx(s[0]);
    c.cell[0][1] = idx(s[1]);
    c.cell[1][0] = idx(s[2]);
    c.cell[1][1] = idx(s[3]);
    return c;
}

static void writePPM16(const std::string& path, int w, int h, const std::vector<uint16_t>& rgb) {
    // "-" streams a contiguous PPM sequence to stdout, so a whole clip can be piped straight into
    // ffmpeg without ever touching disk.
    FILE* f = (path == "-") ? stdout : std::fopen(path.c_str(), "wb");
    if (!f) { std::perror("fopen"); std::exit(1); }
    // Streaming writes 8-bit: ffmpeg's ppm decoder takes 8-bit on a pipe reliably, and the preview
    // is tone-curved and encoded to 8-bit anyway.
    const bool stream8 = (path == "-");
    std::fprintf(f, "P6\n%d %d\n%d\n", w, h, stream8 ? 255 : 65535);
    if (stream8) {
        std::vector<uint8_t> b8(rgb.size());
        for (size_t i = 0; i < rgb.size(); ++i) b8[i] = uint8_t(rgb[i] >> 8);
        std::fwrite(b8.data(), 1, b8.size(), f);
    } else {
        // PPM is big-endian
        std::vector<uint8_t> be(rgb.size() * 2);
        for (size_t i = 0; i < rgb.size(); ++i) {
            be[i * 2]     = uint8_t(rgb[i] >> 8);
            be[i * 2 + 1] = uint8_t(rgb[i] & 0xff);
        }
        std::fwrite(be.data(), 1, be.size(), f);
    }
    std::fclose(f);
}

int main(int argc, char** argv) {
    if (argc < 4) {
        std::fprintf(stderr, "usage: %s FILE.mcraw OUT_PREFIX COUNT [START_FRACTION]\n", argv[0]);
        return 2;
    }
    const std::string path = argv[1];
    const std::string prefix = argv[2];
    const int count = std::atoi(argv[3]);

    motioncam::Decoder dec(path);
    const auto frames = dec.getFrames();
    const auto& md = dec.getContainerMetadata();

    Cfa cfa = parseCfa(md.contains("sensorArrangment") ? md["sensorArrangment"].get<std::string>() : "rggb");
    const double black = md.contains("blackLevel") ? md["blackLevel"][0].get<double>() : 64.0;
    const double white = md.contains("whiteLevel") ? md["whiteLevel"].get<double>() : 1023.0;

    std::fprintf(stderr, "frames=%zu cfa=%s black=%.0f white=%.0f\n", frames.size(),
                md.value("sensorArrangment", std::string("?")).c_str(), black, white);

    std::vector<uint8_t> pixels;
    nlohmann::json meta;

    for (int i = 0; i < count; ++i) {
        const size_t fi = frames.size() * (size_t)(i * 2 + 1) / (size_t)(count * 2); // skip frame 0
        dec.loadFrame(frames[fi], pixels, meta);

        const int w = meta["width"].get<int>();
        const int h = meta["height"].get<int>();
        const auto* src = reinterpret_cast<const uint16_t*>(pixels.data());

        // asShotNeutral describes the neutral subject's RGB; dividing removes the cast.
        double wb[3] = {1.0, 1.0, 1.0};
        if (meta.contains("asShotNeutral") && meta["asShotNeutral"].size() == 3) {
            for (int c = 0; c < 3; ++c) {
                const double n = meta["asShotNeutral"][c].get<double>();
                if (n > 0.0001) wb[c] = 1.0 / n;
            }
        }
        // Keep green at unity so overall exposure doesn't drift.
        const double gscale = wb[1];
        for (double& v : wb) v /= gscale;

        const int ow = w / 2, oh = h / 2;
        std::vector<uint16_t> rgb(size_t(ow) * oh * 3);

        for (int y = 0; y < oh; ++y) {
            for (int x = 0; x < ow; ++x) {
                double acc[3] = {0, 0, 0};
                int cnt[3] = {0, 0, 0};
                for (int dy = 0; dy < 2; ++dy) {
                    for (int dx = 0; dx < 2; ++dx) {
                        const int sx = x * 2 + dx, sy = y * 2 + dy;
                        const double v = src[size_t(sy) * w + sx];
                        const int c = cfa.cell[dy][dx];
                        acc[c] += v;
                        cnt[c] += 1;
                    }
                }
                const size_t o = (size_t(y) * ow + x) * 3;
                for (int c = 0; c < 3; ++c) {
                    double v = cnt[c] ? acc[c] / cnt[c] : 0.0;
                    v = (v - black) / (white - black) * wb[c];
                    v = v < 0 ? 0 : v > 1 ? 1 : v;
                    rgb[o + c] = uint16_t(std::lround(v * 65535.0));
                }
            }
        }

        if (prefix == "-") {
            // Stream mode: the caller joins the frames itself, so write straight to stdout.
            writePPM16("-", ow, oh, rgb);
            std::fflush(stdout);
            std::fprintf(stderr, "  frame %zu, %dx%d\n", fi, ow, oh);
        } else {
            char out[512];
            std::snprintf(out, sizeof(out), "%s_%04d.ppm", prefix.c_str(), i);  // 4 digits: clips can exceed 99 frames
            writePPM16(out, ow, oh, rgb);
            std::fprintf(stderr, "  %s  (frame %zu, %dx%d)\n", out, fi, ow, oh);
        }
    }
    return 0;
}
