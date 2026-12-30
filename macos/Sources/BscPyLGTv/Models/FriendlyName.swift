/// Readable names for the ids webOS uses. Unknown ids are shown as they are.
enum FriendlyName {
    static func of(_ id: String) -> String { names[id] ?? id }

    private static let names = [
        // picture modes
        "cinema": "Cinema", "eco": "Eco", "expert1": "Expert (bright room)",
        "expert2": "Expert (dark room)", "filmMaker": "Filmmaker", "game": "Game",
        "normal": "Standard", "personalized": "Personalized", "photo": "Photo",
        "sports": "Sports", "technicolorExpert": "Technicolor Expert", "vivid": "Vivid",
        "hdr_cinema": "HDR Cinema", "hdr_game": "HDR Game",
        "hdr_technicolorExpert": "HDR Technicolor Expert", "hdr_filmMaker": "HDR Filmmaker",
        "hdr_standard": "HDR Standard", "hdr_vivid": "HDR Vivid",
        "dolby_cinema_bright": "Dolby Vision Cinema (bright room)",
        "dolby_cinema_dark": "Dolby Vision Cinema (dark room)",
        "dolby_game": "Dolby Vision Game",
        // sound outputs
        "tv_speaker": "TV speaker", "external_optical": "Optical", "external_arc": "HDMI ARC",
        "lineout": "Line out", "headphone": "Headphones", "wisa_speaker": "WiSA speakers",
        "lgSoundSync": "LG Sound Sync", "bt_soundbar": "Bluetooth soundbar",
        "tv_speaker_bluetooth": "TV speaker + Bluetooth",
        // sound modes
        "standard": "Standard", "music": "Music", "aiSound": "AI Sound",
        "aiSoundPlus": "AI Sound Plus", "clearVoice": "Clear Voice", "night": "Night",
        "upscale": "Upscale",
        // option values
        "off": "Off", "on": "On", "auto": "Auto", "low": "Low", "medium": "Medium",
        "high": "High", "wide": "Wide", "native": "Native", "natural": "Natural",
        "smooth": "Smooth", "clear": "Clear", "cinemaClear": "Cinema Clear", "user": "User",
    ]
}
