import json
P='$PILOT/'
inv=json.load(open(P+'out/inventory.json')); V={i['id']:'keep' for i in inv}
v='beacon_lobby_view:'; u='beacon_lobby_entry_row_unread:'; s='questions_screen_shared_chat:'
for t in [v+'170',v+'209',v+'345',v+'374',u+'325',u+'348',u+'369','issue_862_composer_read_only_phone_ru:67','questions_phone_text_legibility:404','questions_phone_text_legibility:438',s+'382',s+'404',s+'522']: assert t in V; V[t]='delete'
for t in [v+'358',v+'638',v+'652',v+'555',v+'576',v+'613',v+'807',v+'842',u+'333']: assert t in V; V[t]='table'
for t in ['beacon_lobby_swallowed_failures_logged:47','beacon_lobby_swallowed_failures_logged:73','beacon_lobby_error_mapping:11','beacon_lobby_error_mapping:20']+['questions_receipt_copy:%d'%n for n in(53,82,95,143,151)]: assert t in V; V[t]='merge'
json.dump(V,open(P+'out/verdicts.json','w'),indent=1)
import collections; print(collections.Counter(V.values()))
