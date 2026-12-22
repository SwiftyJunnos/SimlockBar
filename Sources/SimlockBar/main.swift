import Foundation

let args = CommandLine.arguments
if let index = args.firstIndex(of: "--screenshot-dir"), index + 1 < args.count {
    let directory = URL(fileURLWithPath: args[index + 1], isDirectory: true)
    MainActor.assumeIsolated {
        ScreenshotCapturer.run(outputDirectory: directory)
    }
} else {
    SimlockBarApp.main()
}
