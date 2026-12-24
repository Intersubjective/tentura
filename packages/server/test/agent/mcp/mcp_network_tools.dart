const statistics = 'tentura_network_statistics';
const genealogy = 'tentura_invite_genealogy';
const children = 'tentura_invite_genealogy_children';
const relationships = 'tentura_person_relationships';
const mutualTrust = 'tentura_person_mutual_trust';
const memberWebs = 'tentura_request_member_webs';
const changes = 'tentura_network_changes';

const personReads = [genealogy, children, relationships, mutualTrust];
const networkReads = [statistics, ...personReads, memberWebs, changes];
