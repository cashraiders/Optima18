enum VelvetLaunchGlyphs {
    static var configOrigin: String {
        VelvetGlyphKnit.velvetKnit(VelvetGlyphBytesA.originHead, VelvetGlyphBitsA.originTail)
    }

    static var tokenKey: String {
        VelvetGlyphKnit.velvetKnit(VelvetGlyphBytesA.tokenHead, VelvetGlyphBitsA.tokenTail)
    }

    static var encryptedEndpointKey: String {
        VelvetGlyphKnit.velvetKnit(VelvetGlyphBytesA.endpointHead, VelvetGlyphBitsA.endpointTail)
    }

    static var userTrustKey: String {
        VelvetGlyphKnit.velvetKnit(VelvetGlyphBytesA.trustHead, VelvetGlyphBitsA.trustTail)
    }

    static var urlKey: String {
        VelvetGlyphKnit.velvetKnit(VelvetGlyphBytesB.urlHead, VelvetGlyphBitsB.urlTail)
    }

    static var browseDefaultsKey: String {
        VelvetGlyphKnit.velvetKnit(VelvetGlyphBytesB.browseHead, VelvetGlyphBitsB.browseTail)
    }

    static var firstLaunchDefaultsKey: String {
        VelvetGlyphKnit.velvetKnit(VelvetGlyphBytesB.firstHead, VelvetGlyphBitsB.firstTail)
    }
}
