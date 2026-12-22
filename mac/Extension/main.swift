import Foundation
import NetworkExtension

// The system starts this program for the app's transparent proxy.

// Each connection it carries needs a file; programs start with room for
// few. The helper takes 2048 at most.
var files = rlimit()
if getrlimit(RLIMIT_NOFILE, &files) == 0, files.rlim_cur < 4096 {
    files.rlim_cur = min(4096, files.rlim_max)
    setrlimit(RLIMIT_NOFILE, &files)
}
autoreleasepool {
    NEProvider.startSystemExtensionMode()
}
dispatchMain()
