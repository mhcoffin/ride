/// Built once for each course. Camera motion and local effort transitions never
/// change the world-space elevations used by the distant landscape.
struct RiverValleyBackdrop {
    let profile: RiverValleyFloorProfile

    init(terrain: RiverValleyTerrain) {
        profile = RiverValleyFloorProfile(terrain: terrain)
    }
}
