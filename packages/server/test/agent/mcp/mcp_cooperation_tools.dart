const settings = 'tentura_personal_settings';
const availability = 'tentura_availability_set';
const notifications = 'tentura_notification_preferences_set';
const wall = 'tentura_noisy_wall_set';
const blocks = 'tentura_blocks_list';
const inherited = 'tentura_block_inherited';
const preview = 'tentura_block_preview';
const promote = 'tentura_block_promote';
const pin = 'tentura_post_pin';
const unpin = 'tentura_post_unpin';
const profile = 'tentura_profile_update';
const blockPerson = 'tentura_block';

const personalReads = {settings, blocks, inherited, preview};
const writeScopes = {
  availability: 'profile.write',
  notifications: 'profile.write',
  wall: 'trust.write',
  promote: 'trust.write',
  pin: 'requests.write',
  unpin: 'requests.write',
};
