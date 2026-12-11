// [omni] Omni's mark (the website's logo, web/public/logo.png) where the first run named the app beside its icon: a
// template image, so it takes the label colour in light and dark.

import SwiftUI

struct OmniLogoMark: View {
    let side: CGFloat

    var body: some View {
        Image("OmniLogo")
            .resizable()
            .renderingMode(.template)
            .interpolation(.high)
            .scaledToFit()
            .foregroundStyle(Color.hqLabel)
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}
