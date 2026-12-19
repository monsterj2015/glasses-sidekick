import ImageIO
import SwiftUI

/// Small copies of saved photos, kept in memory only. The photos themselves stay on the PC
/// and are fetched with the bearer token like every other request; nothing is written to
/// the phone's disk.
@MainActor
final class ThumbCache {
  static let shared = ThumbCache()
  private let cache = NSCache<NSString, UIImage>()
  /// Photos the PC said it no longer has, so a row does not ask again on every scroll.
  private var gone: Set<String> = []

  init() { cache.countLimit = 120 }

  func image(_ id: String) -> UIImage? { cache.object(forKey: id as NSString) }
  func isGone(_ id: String) -> Bool { gone.contains(id) }

  func load(_ id: String, with client: BackendClient?) async -> UIImage? {
    if let have = image(id) { return have }
    guard !gone.contains(id), let client else { return nil }
    switch await Self.fetch(id, with: client) {
    case .photo(let data):
      guard let small = Self.downsample(data, side: 192) else {
        gone.insert(id)
        return nil
      }
      cache.setObject(small, forKey: id as NSString)
      return small
    case .gone:
      gone.insert(id)
      return nil
    case .failed:
      // The PC could not be reached, or the row scrolled away mid-request. Ask again next time.
      return nil
    }
  }

  enum Fetched {
    case photo(Data)
    /// The PC says it has no photo for this capture (deleted, or past its 30 days).
    case gone
    /// No answer this time. The photo may well be there.
    case failed
  }

  nonisolated static func fetch(_ id: String, with client: BackendClient?) async -> Fetched {
    guard let client else { return .failed }
    do {
      return .photo(try await client.captureImage(id))
    } catch {
      return isGone(error) ? .gone : .failed
    }
  }

  /// Only a 404 means the photo is gone. A dropped connection or a cancelled request does not.
  nonisolated static func isGone(_ error: Error) -> Bool {
    if case .rejected(404, _)? = error as? BackendError { return true }
    return false
  }

  func forget(_ id: String) {
    cache.removeObject(forKey: id as NSString)
    gone.insert(id)
  }

  /// Drops every thumbnail (the app left the screen, or iOS warned about memory). Which
  /// photos are gone is kept, so no row asks the PC again for one.
  func clear() { cache.removeAllObjects() }

  /// Decodes straight to a small bitmap instead of holding the full photo in memory. Also used
  /// for the full-width photos on Glance and in a Brain item, at `PhotoSize.screen`.
  nonisolated static func downsample(_ data: Data, side: CGFloat) -> UIImage? {
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: side,
    ]
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    return UIImage(cgImage: image)
  }
}

/// How large a full-width photo is decoded: a little over the widest iPhone screen in pixels
/// (1,320), so it stays sharp while a 2,400-pixel glasses photo is not held whole.
enum PhotoSize {
  static let screen: CGFloat = 1400
}

/// A photo the phone holds as JPEG bytes, drawn small: decoded to about the size it is shown
/// at, not the whole picture (a 2,400-pixel photo decodes to about 17 MB, and the newest
/// reply card used to decode it on every redraw).
struct PhotoPreview: View {
  let data: Data
  let width: CGFloat
  let height: CGFloat
  @State private var image: UIImage?

  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: Theme.Radius.xs, style: .continuous).fill(Theme.Palette.raised)
      if let image {
        Image(uiImage: image).resizable().scaledToFill()
      }
    }
    .frame(width: width, height: height)
    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.xs, style: .continuous))
    .task(id: data) {
      let side = max(width, height) * 3
      let bytes = data
      image = await Task.detached { ThumbCache.downsample(bytes, side: side) }.value
    }
  }
}

/// The photo saved with a capture, as a small square. Shows the mode's symbol until the
/// photo arrives, and keeps showing it if the photo is gone.
struct CaptureThumb: View {
  @EnvironmentObject private var model: AppModel
  let id: String
  let symbol: String
  let side: CGFloat
  @State private var image: UIImage?

  init(id: String, symbol: String = "photo", side: CGFloat = 48) {
    self.id = id
    self.symbol = symbol
    self.side = side
  }

  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.Palette.raised)
      if let image {
        Image(uiImage: image).resizable().scaledToFill()
      } else {
        Image(systemName: symbol).foregroundStyle(Theme.Palette.text3)
      }
    }
    .frame(width: side, height: side)
    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.Palette.hairline) }
    .accessibilityLabel(image == nil ? "Photo not loaded" : "Saved photo")
    .task(id: id) {
      image = ThumbCache.shared.image(id)
      if image == nil { image = await ThumbCache.shared.load(id, with: model.backend) }
    }
  }
}

/// Two or three choices in a row, in the theme: the chosen one is an aqua pill with dark text.
struct ThemedSegments<Value: Hashable>: View {
  let options: [(value: Value, title: String)]
  @Binding var selection: Value

  var body: some View {
    // Side by side while each title fits on one line; at the largest text sizes they stack,
    // rather than break mid-word ("Time-line").
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 4) { buttons(oneLine: true) }
        .padding(4)
        .background(Theme.Palette.surface, in: Capsule())
        .overlay { Capsule().strokeBorder(Theme.Palette.hairline) }
      VStack(spacing: 4) { buttons(oneLine: false) }
        .padding(4)
        .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.m, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: Theme.Radius.m, style: .continuous).strokeBorder(Theme.Palette.hairline)
        }
    }
  }

  private func buttons(oneLine: Bool) -> some View {
    ForEach(options, id: \.value) { option in
      let chosen = option.value == selection
      Button {
        selection = option.value
      } label: {
        Text(option.title)
          .font(.subheadline.weight(.semibold))
          .lineLimit(oneLine ? 1 : nil)
          .fixedSize(horizontal: oneLine, vertical: false)
          .foregroundStyle(chosen ? Theme.Palette.accentInk : Theme.Palette.text2)
          .padding(.horizontal, oneLine ? 8 : 12)
          .frame(maxWidth: .infinity, minHeight: 36)
          .background(chosen ? Theme.Palette.accent : Color.clear, in: Capsule())
          .contentShape(Capsule())
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(chosen ? [.isSelected] : [])
    }
  }
}
