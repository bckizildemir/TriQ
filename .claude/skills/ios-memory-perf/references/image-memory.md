# Image memory

The single largest source of memory spikes in photo-bearing iOS apps. Two independent defects,
usually both present, and fixing only one leaves most of the cost on the table.

## The arithmetic that sizes the problem

A decoded bitmap costs `width × height × 4` bytes of uncompressed backing store. **File size is
irrelevant to resident cost.**

| Stored image | On disk | Decoded resident |
|---|---|---|
| 3024×4032 camera photo | ~1 MB JPEG | **~48 MB** |
| 2048×2048 capped photo | ~400 KB | ~16 MB |
| 40 pt circle @3x (120×120) | — | **~57 KB** |

So a sheet showing four 40×40 avatars, each backed by a full-res photo, allocates ~190 MB of bitmap to
draw ~230 KB worth of pixels. Do this arithmetic first: it tells you the size of the win before you
write a line of code, and it's the number that goes in the changelog.

`AsyncImage(url:)` decodes the whole bitmap and keeps no decoded-image cache, so scrolling or
re-rendering re-decodes from scratch. That is the mechanism behind "footprint climbs as I scroll".

## Defect 1 — display side decodes full resolution

**Fix:** decode straight to the size you're going to draw, using ImageIO's thumbnail API, and cache the
result. `CGImageSourceCreateThumbnailAtIndex` with `kCGImageSourceThumbnailMaxPixelSize` never
materializes the full-resolution bitmap.

```swift
import UIKit
import ImageIO

/// Loads images from disk *downsampled* to a target pixel size using ImageIO, so a
/// full-resolution bitmap is never decoded into memory just to render a small thumbnail.
enum DownsampledImageLoader {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 120
        return cache
    }()

    /// Returns an already-decoded thumbnail without touching disk, so a view can render
    /// synchronously on first layout when the image was loaded earlier.
    static func cachedImage(for url: URL, maxPixelSize: Int) -> UIImage? {
        guard maxPixelSize > 0 else { return nil }
        return cache.object(forKey: cacheKey(url: url, maxPixelSize: maxPixelSize))
    }

    /// Decodes a downsampled image off the main thread, caching the result.
    static func loadImage(for url: URL, maxPixelSize: Int) async -> UIImage? {
        guard maxPixelSize > 0 else { return nil }
        let key = cacheKey(url: url, maxPixelSize: maxPixelSize)
        if let cached = cache.object(forKey: key) { return cached }

        let image = await Task.detached(priority: .userInitiated) {
            downsample(url: url, maxPixelSize: maxPixelSize)
        }.value
        if let image { cache.setObject(image, forKey: key) }
        return image
    }

    /// Shared by on-disk display loading *and* save-time compression, so both paths agree.
    static func downsampledCGImage(from data: Data, maxPixelSize: Int) -> CGImage? {
        guard maxPixelSize > 0,
              let source = CGImageSourceCreateWithData(
                  data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary
              ) else { return nil }
        return downsampledCGImage(from: source, maxPixelSize: maxPixelSize)
    }

    private static func cacheKey(url: URL, maxPixelSize: Int) -> NSString {
        "\(url.path)|\(maxPixelSize)" as NSString
    }

    private static func downsample(url: URL, maxPixelSize: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(
                  url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary
              ),
              let cgImage = downsampledCGImage(from: source, maxPixelSize: maxPixelSize)
        else { return nil }
        return UIImage(cgImage: cgImage)
    }

    private static func downsampledCGImage(from source: CGImageSource, maxPixelSize: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,   // respects EXIF orientation
            kCGImageSourceShouldCacheImmediately: true,         // decode now, off the main thread
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
```

A drop-in `AsyncImage` replacement for fixed-size displays. Taking a *point* size and multiplying by
`\.displayScale` is what keeps the call sites honest — callers state the layout size they already know,
not a pixel count they'd have to guess:

```swift
struct DownsampledImage<Placeholder: View>: View {
    let url: URL?
    /// Point size of the (square) area the image is displayed in.
    let targetPointSize: CGFloat
    @ViewBuilder let placeholder: () -> Placeholder

    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    private var maxPixelSize: Int { Int((targetPointSize * displayScale).rounded(.up)) }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                placeholder()
            }
        }
        .task(id: TaskKey(path: url?.path, maxPixelSize: maxPixelSize)) { await load() }
    }

    private func load() async {
        guard let url else { image = nil; return }
        if let cached = DownsampledImageLoader.cachedImage(for: url, maxPixelSize: maxPixelSize) {
            image = cached   // synchronous on re-render: no flicker back to placeholder
            return
        }
        image = await DownsampledImageLoader.loadImage(for: url, maxPixelSize: maxPixelSize)
    }

    /// Identity for `.task(id:)` so the decode re-runs when the file or resolution changes.
    private struct TaskKey: Equatable {
        let path: String?
        let maxPixelSize: Int
    }
}
```

Two details that matter more than they look:

- **The synchronous cache check before the async load.** Without it, every re-render flashes the
  placeholder even though the image is in memory.
- **`.task(id:)` keyed on path *and* pixel size.** Keying on the URL alone means a size change (rotation,
  Dynamic Type reflow, a different scale display) keeps serving the old resolution.

### Finish the migration

Partial migrations are the norm and they quietly keep the bug. After swapping the reported site, grep
for every remaining `AsyncImage` and triage each one. Highest priority goes to **scrolling collections**
— a grid card is worse than a one-off sheet because N of them are resident simultaneously and re-decode
on every scroll pass.

**Leave on `AsyncImage` deliberately:** full-screen viewers using `.fit`, where detail is the point and
only one is on screen. Write that decision down; otherwise someone "finishes" the migration and
degrades the viewer.

## Defect 2 — photos stored at the wrong size

This is the root cause behind Defect 1's cost. Look for a "compress" helper that only lowers JPEG
*quality* in a loop and never touches pixel dimensions:

```swift
// The bug: a 3024×4032 photo stays 3024×4032. Only the file gets smaller —
// and the full-res bitmap is re-encoded up to ~9 times to get there.
while data.count > target && quality > 0.1 {
    quality -= 0.1
    data = image.jpegData(compressionQuality: quality)!
}
```

**Fix:** downsample via ImageIO, then encode **once**.

```swift
extension PhotoManager {
    static let photoMaxPixelSize = 2048   // cats / task photos
    static let avatarMaxPixelSize = 512   // only ever shown small

    static func downsampledJPEGData(
        from data: Data,
        maxPixelSize: Int,
        compressionQuality: CGFloat = 0.8
    ) -> Data? {
        guard let cgImage = DownsampledImageLoader.downsampledCGImage(
            from: data, maxPixelSize: maxPixelSize
        ) else { return nil }
        return UIImage(cgImage: cgImage).jpegData(compressionQuality: compressionQuality)
    }
}
```

Then route **every** save path through it. Expect to find three or four copy-pasted `compressImage`
implementations in view models and forms — consolidate and delete the duplicates, or the next feature
reintroduces the bug. Also watch for **encode → decode → re-encode** chains, where one helper hands
`Data` to another that does `UIImage(data:)` and compresses again.

Pick caps from actual display sizes: full-screen photos ~1536–2048 px on the longest edge, avatars
~512 px. This is a one-line change with app-wide reach, because it makes every downstream decode cheap
without touching the call sites.

**Migration caveat to state explicitly:** capping on save only affects *new* saves. Existing photos keep
their original dimensions — the display-side downsampling is what protects them. Offer a one-time
re-compress pass as a follow-up rather than assuming it.

## Related: keep the heavy work off the main actor

Decode + encode + disk write on the main actor is a several-hundred-millisecond hang on a Save button.
Downsample at *ingestion* (when the picker returns `Data`) so the form never holds a full-res original,
and do the write off-main:

```swift
private func savePhotoOffMainActor(for id: UUID, data: Data) async -> String? {
    await Task.detached(priority: .userInitiated) {
        PhotoManager.shared.savePhoto(data, for: id)
    }.value
}
```

Keep only the model mutation on the main actor. See `launch-and-hygiene.md`.

## Verifying an image fix

Footprint, measured while *scrolling the collection* — the fix targets growth-per-item, so a single
snapshot can't show it. Compare "climbs with every card" against "stays flat across the whole grid".
See `measuring.md`.
