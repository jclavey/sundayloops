// SundayLoops' Quick Look thumbnail extension: Finder, the Open and Save
// panels and Spotlight show a .sundayloop file as its design, using the
// thumbnail.png the app saves in every project file, with the app's icon in
// the corner (Apple's text extensionBadge was tried: Finder didn't show it).
// See README.md.

import Foundation
import ImageIO
import QuickLookThumbnailing

@objc(ThumbnailProvider)
final class ThumbnailProvider: QLThumbnailProvider {
  override func provideThumbnail(for request: QLFileThumbnailRequest,
                                 _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
    guard let data = try? Data(contentsOf: request.fileURL, options: .alwaysMapped),
          let png = ProjectZip.thumbnail(in: data),
          let source = CGImageSourceCreateWithData(png as CFData, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          image.width > 0, image.height > 0
    else {
      // No thumbnail (an older or damaged file): Finder shows the document icon.
      handler(nil, CocoaError(.fileReadCorruptFile))
      return
    }
    // The picture's shape, as large as fits the size asked for.
    let max = request.maximumSize
    let aspect = CGFloat(image.width) / CGFloat(image.height)
    var size = CGSize(width: max.width, height: max.width / aspect)
    if size.height > max.height { size = CGSize(width: max.height * aspect, height: max.height) }
    size = CGSize(width: size.width.rounded(), height: size.height.rounded())

    // Too small for a mark (list and column views): the design alone.
    let marked = min(size.width, size.height) >= 64
    let icon = marked ? Self.icon : nil
    let reply = QLThumbnailReply(contextSize: size) { context in
      // The context is in pixels (size × request.scale, 2 on Retina) and isn't scaled for us.
      let w = CGFloat(context.width), h = CGFloat(context.height)
      context.interpolationQuality = .high
      context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
      // The app's icon in the bottom-right corner, so a project isn't mistaken for its exported video.
      if let icon {
        let side = (h * 0.30).rounded(), inset = (h * 0.03).rounded()
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -h * 0.006), blur: h * 0.03, color: CGColor(gray: 0, alpha: 0.6))
        context.draw(icon, in: CGRect(x: w - side - inset, y: inset, width: side, height: side))
        context.restoreGState()
      }
      return true
    }
    handler(reply, nil)
  }

  /// The app's icon (badge.png, copied from src-tauri/icons by the build), read once.
  static let icon: CGImage? = {
    guard let url = Bundle(for: ThumbnailProvider.self).url(forResource: "badge", withExtension: "png"),
          let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
  }()
}
