// A check of ProjectZip from the command line (scripts/build-quicklook.sh --zip):
// prints each file's thumbnail size and writes it into the output folder given.
import Foundation

let args = CommandLine.arguments.dropFirst()
guard let out = args.first else { print("usage: test-zip <out-folder> <file.sundayloop>..."); exit(2) }
var failed = false
for path in args.dropFirst() {
  let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
  guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .alwaysMapped) else { print("unreadable\t\(path)"); failed = true; continue }
  if let png = ProjectZip.thumbnail(in: data) {
    try! png.write(to: URL(fileURLWithPath: out).appendingPathComponent("\(name).png"))
    print("\(png.count)\t\(path)")
  } else {
    print("none\t\(path)")
  }
}
exit(failed ? 1 : 0)
