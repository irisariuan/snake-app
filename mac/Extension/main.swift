import Foundation
import NetworkExtension

// The system starts this program for the app's transparent proxy.
autoreleasepool {
    NEProvider.startSystemExtensionMode()
}
dispatchMain()
