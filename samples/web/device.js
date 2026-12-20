// What each state of this device means (`identity.state` of the kit), in words for who tries the
// samples. An app of yours words them for its people, with its own screens for the way on: linking
// the device from one that is ready (`client.devices.link`), or restoring the backup (`client.backup`).
const WORDS = {
  ready: 'this device is ready',
  new: 'this person has a device already, in another window or browser, and this one holds none of its keys: nothing can be read or sent here. Go on in that window, or load this page again and choose another person',
  forged: 'this browser holds keys of an earlier run of the stack, which the service has forgotten: nothing can be read or sent here. Open a new private window, or delete this site\'s data in the browser and load the page again',
  removed: 'this device was removed from this person\'s list: nothing can be read or sent here',
  replaced: 'this person made new keys on another device: nothing can be read or sent here. Delete this site\'s data in the browser and load the page again'
};

/** @param {{ state: string }|null|undefined} identity - The client's, null until the engine answered. */
export const deviceWords = (identity) => (identity ? WORDS[identity.state] ?? `this device: ${identity.state}` : 'this device is starting');
