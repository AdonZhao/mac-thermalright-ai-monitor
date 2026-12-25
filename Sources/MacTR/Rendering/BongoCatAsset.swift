// BongoCatAsset.swift — embedded classic Bongo Cat head (line-art, from the
// kuroni/bongocat-osu sprite set). Base64 PNG so it works from a bare binary
// with no resource bundle. Rendered by MonitorRenderer's drawBongoCat.

import CoreGraphics
import Foundation
import ImageIO

enum BongoCatAsset {
    static let image: CGImage? = {
        guard let data = Data(base64Encoded: base64PNG),
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil)
        else { return nil }
        // Pre-decode PNG into an uncompressed RGBA bitmap so CoreGraphics does
        // not re-run zlib inflate on every animated frame.
        guard let ctx = CGContext(
            data: nil, width: img.width, height: img.height,
            bitsPerComponent: 8, bytesPerRow: img.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return img }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return ctx.makeImage() ?? img
    }()

    private static let base64PNG =
    "iVBORw0KGgoAAAANSUhEUgAAANwAAABvCAYAAACHBK5aAAAABGdBTUEAALGPC/xhBQAAACBjSFJNAAB6JgAAgIQAAPoAAACA6AAAdTAAAOpgAAA6mAAAF3Cc" +
    "ulE8AAAARGVYSWZNTQAqAAAACAABh2kABAAAAAEAAAAaAAAAAAADoAEAAwAAAAEAAQAAoAIABAAAAAEAAADcoAMABAAAAAEAAABvAAAAAD0FwKEAAAHLaVRY" +
    "dFhNTDpjb20uYWRvYmUueG1wAAAAAAA8eDp4bXBtZXRhIHhtbG5zOng9ImFkb2JlOm5zOm1ldGEvIiB4OnhtcHRrPSJYTVAgQ29yZSA2LjAuMCI+CiAgIDxy" +
    "ZGY6UkRGIHhtbG5zOnJkZj0iaHR0cDovL3d3dy53My5vcmcvMTk5OS8wMi8yMi1yZGYtc3ludGF4LW5zIyI+CiAgICAgIDxyZGY6RGVzY3JpcHRpb24gcmRm" +
    "OmFib3V0PSIiCiAgICAgICAgICAgIHhtbG5zOmV4aWY9Imh0dHA6Ly9ucy5hZG9iZS5jb20vZXhpZi8xLjAvIj4KICAgICAgICAgPGV4aWY6Q29sb3JTcGFj" +
    "ZT4xPC9leGlmOkNvbG9yU3BhY2U+CiAgICAgICAgIDxleGlmOlBpeGVsWERpbWVuc2lvbj4zNDA8L2V4aWY6UGl4ZWxYRGltZW5zaW9uPgogICAgICAgICA8" +
    "ZXhpZjpQaXhlbFlEaW1lbnNpb24+MTcyPC9leGlmOlBpeGVsWURpbWVuc2lvbj4KICAgICAgPC9yZGY6RGVzY3JpcHRpb24+CiAgIDwvcmRmOlJERj4KPC94" +
    "OnhtcG1ldGE+CnGjX6EAACa6SURBVHgB7V0HVFZXtt506SIgIiBVioJiFxG7aCxg1xhjiplkxcQxzqTMSybV9JlkjDqz0kx5aW9MjG3iaBRFxF4iAooUkd67" +
    "9HLftw9eBA3SfhTknH/96/7llnO/e/fd5+zybSLZJAISAYmAREAiIBGQCEgEJAISAYmAREAiIBGQCEgEJAISAYnA3URA624evLsdW1EUrW+++cbo5IGTvZIL" +
    "krX69u1bt3DhwtJZs2ZVdrdzkf29OwhIgWsl7l9++WWvgoIC+/zc/NnxV+LH5OfnG1laWhYO9Ry6vUan5oy1tXX2E088Ud3K3cnVeigCUuBauPCs1Z577jnr" +
    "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"
}
