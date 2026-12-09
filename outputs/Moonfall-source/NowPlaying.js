ObjC.import('AppKit');

// macOS exposes other players' metadata through this private framework.
// Run in an isolated process so an OS API change cannot crash the timer.
function run() {
    const framework = $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework/');
    if (!framework.load) return JSON.stringify({error: 'frameworkUnavailable'});
    const request = $.NSClassFromString('MRNowPlayingRequest');
    if (request.isNil()) return JSON.stringify({error: 'requestUnavailable'});
    const path = request.localNowPlayingPlayerPath;
    if (path.isNil() || path.client.isNil()) return JSON.stringify({error: 'noPlayer'});
    const client = path.client;
    const bundleIdentifier = ObjC.unwrap(client.bundleIdentifier);
    if (bundleIdentifier !== 'com.netease.163music') {
        return JSON.stringify({error: 'differentPlayer', bundleIdentifier: bundleIdentifier});
    }
    const item = request.localNowPlayingItem;
    if (item.isNil()) return JSON.stringify({error: 'noItem'});
    const info = item.nowPlayingInfo;
    if (info.isNil()) return JSON.stringify({error: 'noInfo'});
    function field(name) {
        const value = info.objectForKey('kMRMediaRemoteNowPlayingInfo' + name);
        return value.isNil() ? null : ObjC.deepUnwrap(value);
    }
    return JSON.stringify({
        bundleIdentifier: bundleIdentifier,
        identifier: field('ContentItemIdentifier'),
        title: field('Title') || '未知歌曲',
        artist: field('Artist'),
        duration: field('Duration'),
        elapsed: field('ElapsedTime'),
        rate: field('PlaybackRate'),
        timestamp: field('Timestamp')
    });
}
