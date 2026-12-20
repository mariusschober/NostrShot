package com.nostrpost.app.media;

import java.nio.ByteBuffer;

/** MediaExtractor supplies Annex B for AVC/HEVC. Keep only decoder
 * configuration and picture slices. Drop SEI (including UUID/user data),
 * filler and vendor extensions. Never silently copy unrecognized framing. */
public final class NalFilter {
    private static int start(byte[] b, int i, int end) {
        for (; i + 2 < end; i++) {
            if (b[i] == 0 && b[i+1] == 0 && b[i+2] == 1) return i;
        }
        return end;
    }

    public static int clean(ByteBuffer src, ByteBuffer out, boolean hevc, boolean config) {
        byte[] scratch = new byte[src.remaining()];
        src.duplicate().get(scratch);
        return clean(scratch, scratch.length, out, hevc, config);
    }

    // Scan a reused byte array. A direct-buffer get for every byte is expensive on ART.
    public static int clean(byte[] src, int end, ByteBuffer out, boolean hevc, boolean config) {
        if (end < 0 || end > src.length) throw new IllegalArgumentException("Invalid length");
        int marker = start(src, 0, end);
        if (marker == end) throw new IllegalArgumentException("Invalid video framing");
        out.clear();
        while (marker < end) {
            int from = marker + 3;
            marker = start(src, from, end);
            int to = marker;
            while (to > from && src[to-1] == 0) to--;
            if (to - from < (hevc ? 2 : 1)) throw new IllegalArgumentException("Empty NAL");
            int type = hevc ? (src[from] >> 1) & 63 : src[from] & 31;
            boolean parameter = hevc ? type >= 32 && type <= 34 : type == 7 || type == 8;
            boolean slice = hevc ? type <= 9 || type >= 16 && type <= 21 : type == 1 || type == 5;
            if (parameter || (!config && slice)) {
                out.putInt(1);
                out.put(src, from, to - from);
            }
        }
        out.flip();
        return out.remaining();
    }
}
