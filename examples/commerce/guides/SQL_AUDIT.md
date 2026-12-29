# Commerce SQL audit

This snapshot tracks the 588 original PostgreSQL query and execution sites by source file, function and original line. IDs follow file and source order. The links open the current files. Changes can move lines or consolidate calls into a shared helper. Counts describe call sites, including tests, rather than individual requests.

At the original audit, of 558 Admin sites, 158 moved to shared queries or mutations, 165 already used a bound statement directly or inside SQL, and 235 now use PostgreSQL composition plans. The 30 Storefront calls exercise qualification and fixtures. The inventory also covers 692 top-level statements in 125 SQL files and the two role declarations in the runner.

Migrated sites use Critical for tenant scoping and locks where applicable and Borm for binding and statement construction. PostgreSQL still evaluates computed projections, locking clauses and returning documents. Composition plans assemble clauses and CTE stages while leaving SQL expressions in Admin. Splitting a guarded write, a set operation or a correlated read can change its snapshot, lock order or affected-row count.

The [Critical and Borm implementation guide](SQL_EXTENSIONS.md) groups all 235 additional sites by statement shape.

## Application and qualification calls

| ID | Source | Function | Original line | Decision | Operation or reason |
|---:|---|---|---:|---|---|
| 1 | [admin/access/invites.blood](../admin/access/invites.blood) | `list` | 96 | Existing | Existing builder or embedded bound query |
| 2 | [admin/access/invites.blood](../admin/access/invites.blood) | `get` | 110 | Existing | Existing builder or embedded bound query |
| 3 | [admin/access/invites.blood](../admin/access/invites.blood) | `create` | 135 | Existing | Existing builder or embedded bound query |
| 4 | [admin/access/invites.blood](../admin/access/invites.blood) | `issue` | 148 | Composed | Common table expression |
| 5 | [admin/access/invites.blood](../admin/access/invites.blood) | `accept` | 166 | Composed | Common table expression |
| 6 | [admin/access/invites.blood](../admin/access/invites.blood) | `remove` | 193 | Migrated | Delete on invites |
| 7 | [admin/access/keyadmin.blood](../admin/access/keyadmin.blood) | `list` | 135 | Composed | Joined query |
| 8 | [admin/access/keyadmin.blood](../admin/access/keyadmin.blood) | `get` | 168 | Existing | Existing builder or embedded bound query |
| 9 | [admin/access/keyadmin.blood](../admin/access/keyadmin.blood) | `create` | 195 | Composed | Common table expression |
| 10 | [admin/access/keyadmin.blood](../admin/access/keyadmin.blood) | `update` | 231 | Existing | Existing builder or embedded bound query |
| 11 | [admin/access/keyadmin.blood](../admin/access/keyadmin.blood) | `revoke` | 244 | Composed | Common table expression |
| 12 | [admin/access/keyadmin.blood](../admin/access/keyadmin.blood) | `channels` | 280 | Migrated | Select on api_keys |
| 13 | [admin/access/keyadmin.blood](../admin/access/keyadmin.blood) | `channels` | 287 | Migrated | Select on channels |
| 14 | [admin/access/keyadmin.blood](../admin/access/keyadmin.blood) | `channels` | 293 | Composed | Set operation over expanded input |
| 15 | [admin/access/keyadmin.blood](../admin/access/keyadmin.blood) | `channels` | 303 | Composed | Set operation over expanded input |
| 16 | [admin/access/keyadmin.blood](../admin/access/keyadmin.blood) | `channels` | 308 | Composed | Set operation over expanded input |
| 17 | [admin/access/keyadmin.blood](../admin/access/keyadmin.blood) | `remove` | 320 | Migrated | Delete on api_keys |
| 18 | [admin/access/scope.blood](../admin/access/scope.blood) | `enter` | 46 | Composed | Common table expression |
| 19 | [admin/access/scope.blood](../admin/access/scope.blood) | `enter` | 72 | Migrated | Select on effective_channels |
| 20 | [admin/access/scope.blood](../admin/access/scope.blood) | `enter` | 88 | Existing | Existing builder or embedded bound query |
| 21 | [admin/access/staffroles.blood](../admin/access/staffroles.blood) | `roster` | 190 | Existing | Existing builder or embedded bound query |
| 22 | [admin/access/staffroles.blood](../admin/access/staffroles.blood) | `linked` | 209 | Existing | Existing builder or embedded bound query |
| 23 | [admin/access/staffroles.blood](../admin/access/staffroles.blood) | `listing` | 223 | Migrated | Select on user_roles |
| 24 | [admin/access/staffroles.blood](../admin/access/staffroles.blood) | `grant` | 252 | Composed | Set operation over expanded input |
| 25 | [admin/access/staffroles.blood](../admin/access/staffroles.blood) | `grant` | 257 | Composed | Set operation over expanded input |
| 26 | [admin/access/staffroles.blood](../admin/access/staffroles.blood) | `grant` | 263 | Composed | Set operation over expanded input |
| 27 | [admin/access/staffroles.blood](../admin/access/staffroles.blood) | `grant` | 272 | Composed | Set operation over expanded input |
| 28 | [admin/access/staffroles.blood](../admin/access/staffroles.blood) | `strip` | 293 | Composed | Set operation over expanded input |
| 29 | [admin/access/staffroles.blood](../admin/access/staffroles.blood) | `strip` | 300 | Composed | Set operation over expanded input |
| 30 | [admin/access/staffroles.blood](../admin/access/staffroles.blood) | `withdraw` | 314 | Migrated | Delete on user_roles |
| 31 | [admin/access/staffroles.blood](../admin/access/staffroles.blood) | `link` | 336 | Composed | Set operation over expanded input |
| 32 | [admin/access/staffroles.blood](../admin/access/staffroles.blood) | `revise` | 361 | Migrated | Update on users |
| 33 | [admin/access/staffroles.blood](../admin/access/staffroles.blood) | `reset` | 572 | Composed | Common table expression |
| 34 | [admin/access/users.blood](../admin/access/users.blood) | `list` | 131 | Existing | Existing builder or embedded bound query |
| 35 | [admin/access/users.blood](../admin/access/users.blood) | `get` | 149 | Existing | Existing builder or embedded bound query |
| 36 | [admin/access/users.blood](../admin/access/users.blood) | `create` | 159 | Migrated | Insert on users |
| 37 | [admin/access/users.blood](../admin/access/users.blood) | `update` | 176 | Migrated | Update on users |
| 38 | [admin/access/users.blood](../admin/access/users.blood) | `remove` | 192 | Migrated | Delete on users |
| 39 | [admin/activity/audit.blood](../admin/activity/audit.blood) | `record` | 10 | Existing | Existing builder or embedded bound query |
| 40 | [admin/activity/auditread.blood](../admin/activity/auditread.blood) | `run` | 6 | Migrated | Select on audit |
| 41 | [admin/activity/auditread.blood](../admin/activity/auditread.blood) | `run` | 14 | Migrated | Select on audit |
| 42 | [admin/activity/eventadmin.blood](../admin/activity/eventadmin.blood) | `list` | 27 | Composed | Database function |
| 43 | [admin/activity/eventadmin.blood](../admin/activity/eventadmin.blood) | `one` | 36 | Composed | Database function |
| 44 | [admin/activity/eventadmin.blood](../admin/activity/eventadmin.blood) | `payload` | 45 | Composed | Database function |
| 45 | [admin/activity/eventadmin.blood](../admin/activity/eventadmin.blood) | `subscribers` | 52 | Composed | Database function |
| 46 | [admin/activity/eventadmin.blood](../admin/activity/eventadmin.blood) | `retry` | 60 | Composed | Database function |
| 47 | [admin/activity/eventadmin.blood](../admin/activity/eventadmin.blood) | `discard` | 69 | Composed | Database function |
| 48 | [admin/activity/events.blood](../admin/activity/events.blood) | `list` | 9 | Migrated | Select on outbox |
| 49 | [admin/activity/events.blood](../admin/activity/events.blood) | `emit` | 24 | Existing | Existing builder or embedded bound query |
| 50 | [admin/activity/history.blood](../admin/activity/history.blood) | `list` | 21 | Existing | Existing builder or embedded bound query |
| 51 | [admin/activity/notes.blood](../admin/activity/notes.blood) | `list` | 76 | Migrated | Select on notes |
| 52 | [admin/activity/notes.blood](../admin/activity/notes.blood) | `get` | 89 | Migrated | Select on notes |
| 53 | [admin/activity/notes.blood](../admin/activity/notes.blood) | `create` | 103 | Migrated | Insert on notes |
| 54 | [admin/activity/notes.blood](../admin/activity/notes.blood) | `update` | 118 | Migrated | Update on notes |
| 55 | [admin/activity/notes.blood](../admin/activity/notes.blood) | `remove` | 133 | Migrated | Delete on notes |
| 56 | [admin/activity/notifications.blood](../admin/activity/notifications.blood) | `list` | 51 | Migrated | Select on notifications |
| 57 | [admin/activity/notifications.blood](../admin/activity/notifications.blood) | `get` | 63 | Migrated | Select on notifications |
| 58 | [admin/activity/notifications.blood](../admin/activity/notifications.blood) | `create` | 79 | Migrated | Insert on notifications |
| 59 | [admin/activity/queueread.blood](../admin/activity/queueread.blood) | `queue` | 16 | Composed | JSON aggregation |
| 60 | [admin/activity/queueread.blood](../admin/activity/queueread.blood) | `summary` | 32 | Composed | Summary document from computed counts |
| 61 | [admin/addresses/addressbook.blood](../admin/addresses/addressbook.blood) | `page` | 35 | Existing | Existing builder or embedded bound query |
| 62 | [admin/addresses/addresses.blood](../admin/addresses/addresses.blood) | `list` | 79 | Migrated | Select on addresses |
| 63 | [admin/addresses/addresses.blood](../admin/addresses/addresses.blood) | `get` | 90 | Migrated | Select on addresses |
| 64 | [admin/addresses/addresses.blood](../admin/addresses/addresses.blood) | `create` | 105 | Migrated | Insert on addresses |
| 65 | [admin/addresses/addresses.blood](../admin/addresses/addresses.blood) | `update` | 126 | Migrated | Update on addresses |
| 66 | [admin/addresses/addresses.blood](../admin/addresses/addresses.blood) | `remove` | 150 | Existing | Existing builder or embedded bound query |
| 67 | [admin/addresses/addresses.blood](../admin/addresses/addresses.blood) | `remove` | 154 | Composed | Deleted-address response from supplied JSON |
| 68 | [admin/addresses/addresswrite.blood](../admin/addresses/addresswrite.blood) | `save` | 24 | Migrated | Select on customers |
| 69 | [admin/addresses/addresswrite.blood](../admin/addresses/addresswrite.blood) | `save` | 29 | Composed | Database function |
| 70 | [admin/addresses/contact.blood](../admin/addresses/contact.blood) | `update` | 72 | Composed | Conditional or merged JSON values in the write |
| 71 | [admin/addresses/contact.blood](../admin/addresses/contact.blood) | `update` | 82 | Migrated | Select on lines |
| 72 | [admin/addresses/contact.blood](../admin/addresses/contact.blood) | `update` | 92 | Composed | Conditional or merged JSON values in the write |
| 73 | [admin/admin/admin.blood](../admin/admin/admin.blood) | `publish` | 9 | Migrated | Insert on products |
| 74 | [admin/admin/admin.blood](../admin/admin/admin.blood) | `restock` | 21 | Composed | Atomic balance or stock arithmetic with bound amounts |
| 75 | [admin/admin/admin.blood](../admin/admin/admin.blood) | `create_product` | 35 | Composed | Database function |
| 76 | [admin/admin/adminsearch.blood](../admin/admin/adminsearch.blood) | `run` | 34 | Composed | JSON aggregation |
| 77 | [admin/admin/backoffice.blood](../admin/admin/backoffice.blood) | `list` | 13 | Migrated | Select on orders |
| 78 | [admin/admin/backoffice.blood](../admin/admin/backoffice.blood) | `get` | 24 | Migrated | Select on pending_orders |
| 79 | [admin/admin/register.blood](../admin/admin/register.blood) | `save` | 11 | Composed | Database function |
| 80 | [admin/campaigns/campaignedit.blood](../admin/campaigns/campaignedit.blood) | `update` | 22 | Existing | Existing builder or embedded bound query |
| 81 | [admin/campaigns/campaignedit.blood](../admin/campaigns/campaignedit.blood) | `remove` | 32 | Migrated | Delete on campaigns |
| 82 | [admin/campaigns/campaignlinks.blood](../admin/campaigns/campaignlinks.blood) | `list` | 55 | Composed | JSON aggregation |
| 83 | [admin/campaigns/campaignlinks.blood](../admin/campaigns/campaignlinks.blood) | `apply` | 72 | Migrated | Select on campaigns |
| 84 | [admin/campaigns/campaignlinks.blood](../admin/campaigns/campaignlinks.blood) | `apply` | 76 | Composed | Set operation over expanded input |
| 85 | [admin/campaigns/campaignlinks.blood](../admin/campaigns/campaignlinks.blood) | `apply` | 85 | Composed | Set operation over expanded input |
| 86 | [admin/campaigns/campaignlinks.blood](../admin/campaigns/campaignlinks.blood) | `apply` | 94 | Composed | Set operation over expanded input |
| 87 | [admin/campaigns/campaignlinks.blood](../admin/campaigns/campaignlinks.blood) | `apply` | 100 | Composed | Set operation over expanded input |
| 88 | [admin/campaigns/campaigns.blood](../admin/campaigns/campaigns.blood) | `list` | 66 | Existing | Existing builder or embedded bound query |
| 89 | [admin/campaigns/campaigns.blood](../admin/campaigns/campaigns.blood) | `get` | 75 | Migrated | Select on campaigns |
| 90 | [admin/campaigns/campaigns.blood](../admin/campaigns/campaigns.blood) | `create` | 89 | Migrated | Insert on campaigns |
| 91 | [admin/campaigns/promorules.blood](../admin/campaigns/promorules.blood) | `listed` | 438 | Composed | JSON aggregation |
| 92 | [admin/campaigns/promorules.blood](../admin/campaigns/promorules.blood) | `offered` | 454 | Migrated | Select on promotion_rule_attributes |
| 93 | [admin/campaigns/promorules.blood](../admin/campaigns/promorules.blood) | `values` | 480 | Existing | Existing builder or embedded bound query |
| 94 | [admin/campaigns/promorules.blood](../admin/campaigns/promorules.blood) | `values` | 482 | Composed | Set operation over expanded input |
| 95 | [admin/campaigns/promorules.blood](../admin/campaigns/promorules.blood) | `apply` | 507 | Composed | Database function |
| 96 | [admin/cart/carts.blood](../admin/cart/carts.blood) | `get` | 15 | Existing | Existing builder or embedded bound query |
| 97 | [admin/cart/carts.blood](../admin/cart/carts.blood) | `create` | 30 | Composed | Database function |
| 98 | [admin/cart/carts.blood](../admin/cart/carts.blood) | `create` | 45 | Composed | Database default channel resolution during cart creation |
| 99 | [admin/cart/carts.blood](../admin/cart/carts.blood) | `create` | 54 | Composed | Database default channel resolution during cart creation |
| 100 | [admin/cart/carts.blood](../admin/cart/carts.blood) | `check_stock` | 80 | Composed | Cart eligibility or availability function |
| 101 | [admin/cart/lineitem.blood](../admin/cart/lineitem.blood) | `change` | 36 | Migrated | Select on lines |
| 102 | [admin/cart/lineitem.blood](../admin/cart/lineitem.blood) | `change` | 55 | Existing | Existing builder or embedded bound query |
| 103 | [admin/cart/lineitem.blood](../admin/cart/lineitem.blood) | `add` | 80 | Composed | Common table expression |
| 104 | [admin/cart/reserve.blood](../admin/cart/reserve.blood) | `stock` | 10 | Composed | Common table expression |
| 105 | [admin/cart/reserve.blood](../admin/cart/reserve.blood) | `stock` | 32 | Composed | Cross-table stock selection or deduction |
| 106 | [admin/cart/reserve.blood](../admin/cart/reserve.blood) | `stock` | 43 | Composed | Database function |
| 107 | [admin/cart/reserve.blood](../admin/cart/reserve.blood) | `stock` | 46 | Composed | Cross-table stock selection or deduction |
| 108 | [admin/cart/reserve.blood](../admin/cart/reserve.blood) | `shippable` | 62 | Composed | Common table expression |
| 109 | [admin/cart/workflow.blood](../admin/cart/workflow.blood) | `price` | 8 | Composed | Joined query |
| 110 | [admin/cart/workflow.blood](../admin/cart/workflow.blood) | `price` | 28 | Composed | Conditional or merged JSON values in the write |
| 111 | [admin/cart/workflow.blood](../admin/cart/workflow.blood) | `complete` | 48 | Composed | Joined query |
| 112 | [admin/cart/workflow.blood](../admin/cart/workflow.blood) | `complete` | 92 | Composed | Joined query |
| 113 | [admin/cart/workflow.blood](../admin/cart/workflow.blood) | `complete` | 100 | Composed | Joined query |
| 114 | [admin/cart/workflow.blood](../admin/cart/workflow.blood) | `complete` | 117 | Composed | Session transition from matching collection |
| 115 | [admin/cart/workflow.blood](../admin/cart/workflow.blood) | `transition` | 154 | Existing | Existing builder or embedded bound query |
| 116 | [admin/cart/workflow.blood](../admin/cart/workflow.blood) | `savings` | 163 | Composed | Priority selection across pricing sources |
| 117 | [admin/catalog/cataloglinks.blood](../admin/catalog/cataloglinks.blood) | `list` | 89 | Composed | Joined query |
| 118 | [admin/catalog/cataloglinks.blood](../admin/catalog/cataloglinks.blood) | `update` | 121 | Composed | Set operation over expanded input |
| 119 | [admin/catalog/cataloglinks.blood](../admin/catalog/cataloglinks.blood) | `update` | 129 | Composed | Set operation over expanded input |
| 120 | [admin/catalog/catalogwrite.blood](../admin/catalog/catalogwrite.blood) | `run` | 14 | Composed | Database function |
| 121 | [admin/catalog/collectionread.blood](../admin/catalog/collectionread.blood) | `collection` | 23 | Existing | Existing builder or embedded bound query |
| 122 | [admin/catalog/discovery.blood](../admin/catalog/discovery.blood) | `find` | 57 | Composed | Common table expression |
| 123 | [admin/catalog/search.blood](../admin/catalog/search.blood) | `list` | 95 | Existing | Existing builder or embedded bound query |
| 124 | [admin/catalog/taxonomy.blood](../admin/catalog/taxonomy.blood) | `list` | 147 | Migrated | Select on taxonomy |
| 125 | [admin/catalog/taxonomy.blood](../admin/catalog/taxonomy.blood) | `store_entry` | 191 | Existing | Existing builder or embedded bound query |
| 126 | [admin/catalog/taxonomy.blood](../admin/catalog/taxonomy.blood) | `page` | 227 | Composed | Common table expression |
| 127 | [admin/catalog/taxonomy.blood](../admin/catalog/taxonomy.blood) | `page` | 244 | Composed | Common table expression |
| 128 | [admin/catalog/taxonomy.blood](../admin/catalog/taxonomy.blood) | `get` | 277 | Migrated | Select on taxonomy |
| 129 | [admin/catalog/taxonomy.blood](../admin/catalog/taxonomy.blood) | `create` | 311 | Existing | Existing builder or embedded bound query |
| 130 | [admin/catalog/taxonomy.blood](../admin/catalog/taxonomy.blood) | `create` | 314 | Composed | Nullable taxonomy values and computed fields |
| 131 | [admin/channels/channeledit.blood](../admin/channels/channeledit.blood) | `update` | 36 | Existing | Existing builder or embedded bound query |
| 132 | [admin/channels/channeledit.blood](../admin/channels/channeledit.blood) | `remove` | 48 | Migrated | Delete on channels |
| 133 | [admin/channels/channellinks.blood](../admin/channels/channellinks.blood) | `list` | 60 | Composed | JSON aggregation |
| 134 | [admin/channels/channellinks.blood](../admin/channels/channellinks.blood) | `update` | 85 | Migrated | Select on channels |
| 135 | [admin/channels/channellinks.blood](../admin/channels/channellinks.blood) | `update` | 92 | Composed | Set operation over expanded input |
| 136 | [admin/channels/channels.blood](../admin/channels/channels.blood) | `list` | 87 | Existing | Existing builder or embedded bound query |
| 137 | [admin/channels/channels.blood](../admin/channels/channels.blood) | `get` | 99 | Existing | Existing builder or embedded bound query |
| 138 | [admin/channels/channels.blood](../admin/channels/channels.blood) | `create` | 132 | Existing | Existing builder or embedded bound query |
| 139 | [admin/channels/stores.blood](../admin/channels/stores.blood) | `list` | 101 | Existing | Existing builder or embedded bound query |
| 140 | [admin/channels/stores.blood](../admin/channels/stores.blood) | `get` | 113 | Existing | Existing builder or embedded bound query |
| 141 | [admin/channels/stores.blood](../admin/channels/stores.blood) | `create` | 135 | Existing | Existing builder or embedded bound query |
| 142 | [admin/channels/stores.blood](../admin/channels/stores.blood) | `update` | 161 | Existing | Existing builder or embedded bound query |
| 143 | [admin/configuration/featureinfo.blood](../admin/configuration/featureinfo.blood) | `sync` | 76 | Composed | Database function |
| 144 | [admin/configuration/featureinfo.blood](../admin/configuration/featureinfo.blood) | `modules` | 100 | Existing | Existing builder or embedded bound query |
| 145 | [admin/configuration/featureinfo.blood](../admin/configuration/featureinfo.blood) | `plugins` | 117 | Existing | Existing builder or embedded bound query |
| 146 | [admin/configuration/featureinfo.blood](../admin/configuration/featureinfo.blood) | `flags` | 135 | Existing | Existing builder or embedded bound query |
| 147 | [admin/configuration/featureinfo.blood](../admin/configuration/featureinfo.blood) | `providers` | 165 | Existing | Existing builder or embedded bound query |
| 148 | [admin/configuration/layoutconfig.blood](../admin/configuration/layoutconfig.blood) | `list` | 64 | Composed | Common table expression |
| 149 | [admin/configuration/layoutconfig.blood](../admin/configuration/layoutconfig.blood) | `view` | 90 | Composed | Common table expression |
| 150 | [admin/configuration/layoutconfig.blood](../admin/configuration/layoutconfig.blood) | `save` | 130 | Composed | Database function |
| 151 | [admin/configuration/layoutconfig.blood](../admin/configuration/layoutconfig.blood) | `clear` | 160 | Existing | Existing builder or embedded bound query |
| 152 | [admin/configuration/layoutconfig.blood](../admin/configuration/layoutconfig.blood) | `clear` | 170 | Existing | Existing builder or embedded bound query |
| 153 | [admin/configuration/resources.blood](../admin/configuration/resources.blood) | `resources` | 21 | Existing | Existing builder or embedded bound query |
| 154 | [admin/configuration/resources.blood](../admin/configuration/resources.blood) | `resources` | 29 | Existing | Existing builder or embedded bound query |
| 155 | [admin/configuration/resources.blood](../admin/configuration/resources.blood) | `resources` | 36 | Composed | Related-row guard in the mutation |
| 156 | [admin/configuration/resources.blood](../admin/configuration/resources.blood) | `resources` | 55 | Existing | Existing builder or embedded bound query |
| 157 | [admin/configuration/viewconfig.blood](../admin/configuration/viewconfig.blood) | `entities` | 133 | Composed | Database function |
| 158 | [admin/configuration/viewconfig.blood](../admin/configuration/viewconfig.blood) | `columns` | 145 | Composed | Database view metadata functions |
| 159 | [admin/configuration/viewconfig.blood](../admin/configuration/viewconfig.blood) | `list` | 158 | Composed | Database function |
| 160 | [admin/configuration/viewconfig.blood](../admin/configuration/viewconfig.blood) | `show` | 168 | Composed | Database function |
| 161 | [admin/configuration/viewconfig.blood](../admin/configuration/viewconfig.blood) | `save` | 179 | Composed | Database function |
| 162 | [admin/configuration/viewconfig.blood](../admin/configuration/viewconfig.blood) | `remove` | 195 | Composed | Database function |
| 163 | [admin/configuration/viewconfig.blood](../admin/configuration/viewconfig.blood) | `active` | 208 | Composed | Database function |
| 164 | [admin/configuration/viewconfig.blood](../admin/configuration/viewconfig.blood) | `choose` | 218 | Composed | Database function |
| 165 | [admin/customers/customeradmin.blood](../admin/customers/customeradmin.blood) | `create` | 25 | Migrated | Insert on customers |
| 166 | [admin/customers/customeradmin.blood](../admin/customers/customeradmin.blood) | `write` | 115 | Composed | Database function |
| 167 | [admin/customers/customeradmin.blood](../admin/customers/customeradmin.blood) | `documents` | 162 | Existing | Existing builder or embedded bound query |
| 168 | [admin/customers/customerlinks.blood](../admin/customers/customerlinks.blood) | `list` | 68 | Existing | Existing builder or embedded bound query |
| 169 | [admin/customers/customerlinks.blood](../admin/customers/customerlinks.blood) | `apply` | 99 | Migrated | Select on groups |
| 170 | [admin/customers/customerlinks.blood](../admin/customers/customerlinks.blood) | `apply` | 111 | Composed | Set operation over expanded input |
| 171 | [admin/customers/customerremove.blood](../admin/customers/customerremove.blood) | `remove` | 47 | Existing | Existing builder or embedded bound query |
| 172 | [admin/customers/customerremove.blood](../admin/customers/customerremove.blood) | `remove` | 56 | Existing | Existing builder or embedded bound query |
| 173 | [admin/customers/customerremove.blood](../admin/customers/customerremove.blood) | `remove` | 74 | Existing | Existing builder or embedded bound query |
| 174 | [admin/customers/customerremove.blood](../admin/customers/customerremove.blood) | `remove` | 85 | Composed | Insert from a source row in one snapshot |
| 175 | [admin/customers/customerremove.blood](../admin/customers/customerremove.blood) | `remove` | 99 | Existing | Existing builder or embedded bound query |
| 176 | [admin/customers/customers.blood](../admin/customers/customers.blood) | `get` | 22 | Existing | Existing builder or embedded bound query |
| 177 | [admin/customers/groupapi.blood](../admin/customers/groupapi.blood) | `documents` | 24 | Existing | Existing builder or embedded bound query |
| 178 | [admin/customers/groupapi.blood](../admin/customers/groupapi.blood) | `patch` | 44 | Composed | Database function |
| 179 | [admin/customers/groupedit.blood](../admin/customers/groupedit.blood) | `update` | 20 | Composed | Set operation over expanded input |
| 180 | [admin/customers/groupedit.blood](../admin/customers/groupedit.blood) | `remove` | 35 | Migrated | Delete on groups |
| 181 | [admin/customers/groups.blood](../admin/customers/groups.blood) | `create` | 39 | Existing | Existing builder or embedded bound query |
| 182 | [admin/customers/groups.blood](../admin/customers/groups.blood) | `create` | 40 | Composed | Set operation over expanded input |
| 183 | [admin/customers/memberships.blood](../admin/customers/memberships.blood) | `list` | 17 | Composed | JSON aggregation |
| 184 | [admin/customers/memberships.blood](../admin/customers/memberships.blood) | `update` | 35 | Composed | Database function |
| 185 | [admin/customers/memberships.blood](../admin/customers/memberships.blood) | `update` | 49 | Composed | Set operation over expanded input |
| 186 | [admin/db.blood](../admin/db.blood) | `owned` | 52 | Existing | Existing builder or embedded bound query |
| 187 | [admin/db.blood](../admin/db.blood) | `lookup` | 71 | Existing | Existing builder or embedded bound query |
| 188 | [admin/db.blood](../admin/db.blood) | `lookup` | 75 | Existing | Existing builder or embedded bound query |
| 189 | [admin/db.blood](../admin/db.blood) | `clear_links` | 90 | Existing | Existing builder or embedded bound query |
| 190 | [admin/fulfillment/fulfilladmin.blood](../admin/fulfillment/fulfilladmin.blood) | `get` | 160 | Migrated | Select on fulfillments |
| 191 | [admin/fulfillment/fulfilladmin.blood](../admin/fulfillment/fulfilladmin.blood) | `order` | 177 | Composed | JSON aggregation |
| 192 | [admin/fulfillment/fulfilladmin.blood](../admin/fulfillment/fulfilladmin.blood) | `held` | 199 | Migrated | Select on fulfillments |
| 193 | [admin/fulfillment/fulfilladmin.blood](../admin/fulfillment/fulfilladmin.blood) | `create` | 232 | Composed | Common table expression |
| 194 | [admin/fulfillment/fulfilladmin.blood](../admin/fulfillment/fulfilladmin.blood) | `cancel` | 279 | Existing | Existing builder or embedded bound query |
| 195 | [admin/fulfillment/fulfilladmin.blood](../admin/fulfillment/fulfilladmin.blood) | `ship` | 298 | Composed | Conditional or merged JSON values in the write |
| 196 | [admin/fulfillment/fulfilladmin.blood](../admin/fulfillment/fulfilladmin.blood) | `ship` | 314 | Existing | Existing builder or embedded bound query |
| 197 | [admin/fulfillment/fulfilladmin.blood](../admin/fulfillment/fulfilladmin.blood) | `deliver` | 330 | Migrated | Update on fulfillments |
| 198 | [admin/fulfillment/fulfilladmin.blood](../admin/fulfillment/fulfilladmin.blood) | `deliver` | 337 | Composed | Related-row guard in the mutation |
| 199 | [admin/fulfillment/fulfillmentcfg.blood](../admin/fulfillment/fulfillmentcfg.blood) | `install` | 233 | Composed | Database function |
| 200 | [admin/fulfillment/fulfillmentcfg.blood](../admin/fulfillment/fulfillmentcfg.blood) | `show` | 247 | Composed | Joined query |
| 201 | [admin/fulfillment/fulfillmentcfg.blood](../admin/fulfillment/fulfillmentcfg.blood) | `list` | 277 | Composed | Common table expression |
| 202 | [admin/fulfillment/fulfillmentcfg.blood](../admin/fulfillment/fulfillmentcfg.blood) | `options` | 311 | Migrated | Select on fulfillment_provider_options |
| 203 | [admin/fulfillment/fulfillmentcfg.blood](../admin/fulfillment/fulfillmentcfg.blood) | `providers` | 340 | Migrated | Select on fulfillment_providers |
| 204 | [admin/fulfillment/fulfillmentcfg.blood](../admin/fulfillment/fulfillmentcfg.blood) | `providers` | 346 | Composed | Set operation over expanded input |
| 205 | [admin/fulfillment/fulfillmentcfg.blood](../admin/fulfillment/fulfillmentcfg.blood) | `providers` | 358 | Composed | Set operation over expanded input |
| 206 | [admin/fulfillment/fulfillmentcfg.blood](../admin/fulfillment/fulfillmentcfg.blood) | `providers` | 364 | Composed | Set operation over expanded input |
| 207 | [admin/fulfillment/fulfillmentcfg.blood](../admin/fulfillment/fulfillmentcfg.blood) | `channels` | 382 | Migrated | Select on channels |
| 208 | [admin/fulfillment/fulfillmentcfg.blood](../admin/fulfillment/fulfillmentcfg.blood) | `channels` | 388 | Composed | Set operation over expanded input |
| 209 | [admin/fulfillment/fulfillmentcfg.blood](../admin/fulfillment/fulfillmentcfg.blood) | `channels` | 398 | Composed | Set operation over expanded input |
| 210 | [admin/fulfillment/fulfillmentcfg.blood](../admin/fulfillment/fulfillmentcfg.blood) | `channels` | 404 | Composed | Set operation over expanded input |
| 211 | [admin/fulfillment/fulfillmentcfg.blood](../admin/fulfillment/fulfillmentcfg.blood) | `sets` | 424 | Migrated | Select on locations |
| 212 | [admin/fulfillment/fulfillmentcfg.blood](../admin/fulfillment/fulfillmentcfg.blood) | `sets` | 429 | Migrated | Select on location_fulfillment_sets |
| 213 | [admin/fulfillment/fulfillmentcfg.blood](../admin/fulfillment/fulfillmentcfg.blood) | `sets` | 435 | Migrated | Select on location_fulfillment_sets |
| 214 | [admin/fulfillment/fulfillmentcfg.blood](../admin/fulfillment/fulfillmentcfg.blood) | `sets` | 440 | Composed | Common table expression |
| 215 | [admin/fulfillment/labelsadmin.blood](../admin/fulfillment/labelsadmin.blood) | `listed` | 133 | Composed | JSON aggregation |
| 216 | [admin/fulfillment/labelsadmin.blood](../admin/fulfillment/labelsadmin.blood) | `shown` | 153 | Migrated | Select on property_labels |
| 217 | [admin/fulfillment/labelsadmin.blood](../admin/fulfillment/labelsadmin.blood) | `revised` | 191 | Existing | Existing builder or embedded bound query |
| 218 | [admin/fulfillment/labelsadmin.blood](../admin/fulfillment/labelsadmin.blood) | `deleted` | 202 | Migrated | Delete on property_labels |
| 219 | [admin/fulfillment/labelsadmin.blood](../admin/fulfillment/labelsadmin.blood) | `batched` | 235 | Composed | Set operation over expanded input |
| 220 | [admin/fulfillment/labelsadmin.blood](../admin/fulfillment/labelsadmin.blood) | `inserted` | 261 | Composed | Set operation over expanded input |
| 221 | [admin/fulfillment/labelsadmin.blood](../admin/fulfillment/labelsadmin.blood) | `corrected` | 274 | Composed | Set operation over expanded input |
| 222 | [admin/fulfillment/labelsadmin.blood](../admin/fulfillment/labelsadmin.blood) | `erased` | 289 | Composed | Set operation over expanded input |
| 223 | [admin/fulfillment/locations.blood](../admin/fulfillment/locations.blood) | `list` | 103 | Existing | Existing builder or embedded bound query |
| 224 | [admin/fulfillment/locations.blood](../admin/fulfillment/locations.blood) | `get` | 114 | Existing | Existing builder or embedded bound query |
| 225 | [admin/fulfillment/locations.blood](../admin/fulfillment/locations.blood) | `register` | 124 | Composed | Common table expression |
| 226 | [admin/fulfillment/locations.blood](../admin/fulfillment/locations.blood) | `patch` | 156 | Composed | Common table expression |
| 227 | [admin/fulfillment/locations.blood](../admin/fulfillment/locations.blood) | `create` | 193 | Migrated | Insert on locations |
| 228 | [admin/fulfillment/locations.blood](../admin/fulfillment/locations.blood) | `update` | 210 | Composed | Conditional or merged JSON values in the write |
| 229 | [admin/fulfillment/locations.blood](../admin/fulfillment/locations.blood) | `remove` | 226 | Composed | Joined delete using fulfillment sets |
| 230 | [admin/fulfillment/locations.blood](../admin/fulfillment/locations.blood) | `remove` | 230 | Migrated | Delete on locations |
| 231 | [admin/fulfillment/warehouse.blood](../admin/fulfillment/warehouse.blood) | `list` | 64 | Migrated | Select on warehouse |
| 232 | [admin/fulfillment/warehouse.blood](../admin/fulfillment/warehouse.blood) | `get` | 75 | Migrated | Select on warehouse |
| 233 | [admin/fulfillment/warehouse.blood](../admin/fulfillment/warehouse.blood) | `create` | 96 | Existing | Existing builder or embedded bound query |
| 234 | [admin/fulfillment/warehouse.blood](../admin/fulfillment/warehouse.blood) | `update` | 109 | Migrated | Update on warehouse |
| 235 | [admin/fulfillment/warehouse.blood](../admin/fulfillment/warehouse.blood) | `remove` | 124 | Migrated | Delete on warehouse |
| 236 | [admin/inventory/levelbatch.blood](../admin/inventory/levelbatch.blood) | `anchored` | 188 | Existing | Existing builder or embedded bound query |
| 237 | [admin/inventory/levelbatch.blood](../admin/inventory/levelbatch.blood) | `anchored` | 196 | Existing | Existing builder or embedded bound query |
| 238 | [admin/inventory/levelbatch.blood](../admin/inventory/levelbatch.blood) | `write` | 224 | Composed | Common table expression |
| 239 | [admin/inventory/levelbatch.blood](../admin/inventory/levelbatch.blood) | `write` | 238 | Composed | Common table expression |
| 240 | [admin/inventory/levelbatch.blood](../admin/inventory/levelbatch.blood) | `write` | 262 | Composed | Common table expression |
| 241 | [admin/inventory/levelbatch.blood](../admin/inventory/levelbatch.blood) | `adjust` | 308 | Migrated | Select on reservations |
| 242 | [admin/inventory/levelbatch.blood](../admin/inventory/levelbatch.blood) | `adjust` | 318 | Composed | Atomic balance or stock arithmetic with bound amounts |
| 243 | [admin/inventory/levelbatch.blood](../admin/inventory/levelbatch.blood) | `adjust` | 325 | Composed | Atomic balance or stock arithmetic with bound amounts |
| 244 | [admin/inventory/levelbatch.blood](../admin/inventory/levelbatch.blood) | `adjust` | 340 | Existing | Existing builder or embedded bound query |
| 245 | [admin/inventory/levelread.blood](../admin/inventory/levelread.blood) | `run` | 12 | Existing | Existing builder or embedded bound query |
| 246 | [admin/inventory/levelwrite.blood](../admin/inventory/levelwrite.blood) | `get` | 84 | Migrated | Select on stock_levels |
| 247 | [admin/inventory/levelwrite.blood](../admin/inventory/levelwrite.blood) | `create` | 110 | Composed | Common table expression |
| 248 | [admin/inventory/levelwrite.blood](../admin/inventory/levelwrite.blood) | `create` | 126 | Migrated | Select on products |
| 249 | [admin/inventory/levelwrite.blood](../admin/inventory/levelwrite.blood) | `create` | 131 | Migrated | Insert on stock_levels |
| 250 | [admin/inventory/levelwrite.blood](../admin/inventory/levelwrite.blood) | `unlocked` | 150 | Existing | Existing builder or embedded bound query |
| 251 | [admin/inventory/levelwrite.blood](../admin/inventory/levelwrite.blood) | `update` | 159 | Composed | Stock conversion and reservation guard |
| 252 | [admin/inventory/levelwrite.blood](../admin/inventory/levelwrite.blood) | `update` | 176 | Existing | Existing builder or embedded bound query |
| 253 | [admin/inventory/levelwrite.blood](../admin/inventory/levelwrite.blood) | `remove` | 184 | Migrated | Delete on stock_levels |
| 254 | [admin/inventory/reservations.blood](../admin/inventory/reservations.blood) | `list` | 57 | Existing | Existing builder or embedded bound query |
| 255 | [admin/inventory/reservations.blood](../admin/inventory/reservations.blood) | `get` | 70 | Existing | Existing builder or embedded bound query |
| 256 | [admin/inventory/reservations.blood](../admin/inventory/reservations.blood) | `create` | 85 | Migrated | Insert on reservations |
| 257 | [admin/inventory/reservations.blood](../admin/inventory/reservations.blood) | `create` | 91 | Composed | Atomic balance or stock arithmetic with bound amounts |
| 258 | [admin/inventory/reservations.blood](../admin/inventory/reservations.blood) | `remove` | 107 | Composed | Common table expression |
| 259 | [admin/inventory/stocklevels.blood](../admin/inventory/stocklevels.blood) | `list` | 60 | Existing | Existing builder or embedded bound query |
| 260 | [admin/inventory/stocklevels.blood](../admin/inventory/stocklevels.blood) | `get` | 71 | Migrated | Select on stock_levels |
| 261 | [admin/inventory/stocklevels.blood](../admin/inventory/stocklevels.blood) | `create` | 89 | Migrated | Insert on stock_levels |
| 262 | [admin/jobs/artifacts.blood](../admin/jobs/artifacts.blood) | `list` | 147 | Migrated | Select on artifacts |
| 263 | [admin/jobs/artifacts.blood](../admin/jobs/artifacts.blood) | `get` | 160 | Migrated | Select on artifacts |
| 264 | [admin/jobs/artifacts.blood](../admin/jobs/artifacts.blood) | `create` | 176 | Migrated | Insert on artifacts |
| 265 | [admin/jobs/artifacts.blood](../admin/jobs/artifacts.blood) | `remove` | 192 | Migrated | Delete on artifacts |
| 266 | [admin/jobs/artifacts.blood](../admin/jobs/artifacts.blood) | `issue` | 303 | Composed | Common table expression |
| 267 | [admin/jobs/artifacts.blood](../admin/jobs/artifacts.blood) | `upload` | 328 | Composed | Pre-authentication digest and expiry lookup |
| 268 | [admin/jobs/artifacts.blood](../admin/jobs/artifacts.blood) | `upload` | 339 | Composed | Common table expression |
| 269 | [admin/jobs/dataexports.blood](../admin/jobs/dataexports.blood) | `sheet` | 137 | Composed | Database function |
| 270 | [admin/jobs/dataexports.blood](../admin/jobs/dataexports.blood) | `sheet` | 165 | Migrated | Insert on artifacts |
| 271 | [admin/jobs/dataexports.blood](../admin/jobs/dataexports.blood) | `sheet` | 175 | Migrated | Insert on dataexports |
| 272 | [admin/jobs/executions.blood](../admin/jobs/executions.blood) | `run` | 15 | Migrated | Select on workflow_executions |
| 273 | [admin/jobs/executions.blood](../admin/jobs/executions.blood) | `run` | 29 | Composed | Joined query |
| 274 | [admin/jobs/executions.blood](../admin/jobs/executions.blood) | `run` | 51 | Composed | Database function |
| 275 | [admin/jobs/executions.blood](../admin/jobs/executions.blood) | `run` | 59 | Composed | JSON aggregation |
| 276 | [admin/jobs/indexjobs.blood](../admin/jobs/indexjobs.blood) | `reindex` | 46 | Composed | Database function |
| 277 | [admin/jobs/indexjobs.blood](../admin/jobs/indexjobs.blood) | `discard` | 64 | Composed | Database function |
| 278 | [admin/jobs/indexjobs.blood](../admin/jobs/indexjobs.blood) | `sync` | 78 | Composed | Database function |
| 279 | [admin/jobs/indexread.blood](../admin/jobs/indexread.blood) | `list` | 20 | Existing | Existing builder or embedded bound query |
| 280 | [admin/jobs/indexread.blood](../admin/jobs/indexread.blood) | `details` | 34 | Migrated | Select on products |
| 281 | [admin/localization/currencyread.blood](../admin/localization/currencyread.blood) | `run` | 57 | Existing | Existing builder or embedded bound query |
| 282 | [admin/localization/currencyread.blood](../admin/localization/currencyread.blood) | `run` | 74 | Existing | Existing builder or embedded bound query |
| 283 | [admin/localization/localecfg.blood](../admin/localization/localecfg.blood) | `settings` | 116 | Existing | Existing builder or embedded bound query |
| 284 | [admin/localization/localecfg.blood](../admin/localization/localecfg.blood) | `entities` | 139 | Composed | Common table expression |
| 285 | [admin/localization/localecfg.blood](../admin/localization/localecfg.blood) | `coverage` | 194 | Composed | Common table expression |
| 286 | [admin/localization/localecfg.blood](../admin/localization/localecfg.blood) | `apply` | 238 | Composed | Set operation over expanded input |
| 287 | [admin/localization/localecfg.blood](../admin/localization/localecfg.blood) | `apply` | 250 | Composed | Set operation over expanded input |
| 288 | [admin/localization/localecfg.blood](../admin/localization/localecfg.blood) | `apply` | 270 | Composed | Set operation over expanded input |
| 289 | [admin/localization/localecfg.blood](../admin/localization/localecfg.blood) | `apply` | 278 | Composed | Set operation over expanded input |
| 290 | [admin/localization/localeread.blood](../admin/localization/localeread.blood) | `run` | 6 | Migrated | Select on locales |
| 291 | [admin/localization/locales.blood](../admin/localization/locales.blood) | `list` | 88 | Existing | Existing builder or embedded bound query |
| 292 | [admin/localization/locales.blood](../admin/localization/locales.blood) | `create` | 107 | Migrated | Insert on locales |
| 293 | [admin/localization/locales.blood](../admin/localization/locales.blood) | `create` | 112 | Migrated | Select on locales |
| 294 | [admin/localization/locales.blood](../admin/localization/locales.blood) | `storefront` | 156 | Existing | Existing builder or embedded bound query |
| 295 | [admin/localization/locales.blood](../admin/localization/locales.blood) | `configure` | 180 | Existing | Existing builder or embedded bound query |
| 296 | [admin/localization/locales.blood](../admin/localization/locales.blood) | `configure` | 183 | Composed | Common table expression |
| 297 | [admin/localization/transbatch.blood](../admin/localization/transbatch.blood) | `run` | 118 | Composed | Common table expression |
| 298 | [admin/localization/transfers.blood](../admin/localization/transfers.blood) | `request` | 20 | Composed | Transfer conflict update |
| 299 | [admin/localization/transfers.blood](../admin/localization/transfers.blood) | `accept` | 36 | Migrated | Update on transfers |
| 300 | [admin/localization/transfers.blood](../admin/localization/transfers.blood) | `accept` | 52 | Existing | Existing builder or embedded bound query |
| 301 | [admin/localization/transfers.blood](../admin/localization/transfers.blood) | `decline` | 69 | Existing | Existing builder or embedded bound query |
| 302 | [admin/localization/transfers.blood](../admin/localization/transfers.blood) | `cancel` | 86 | Existing | Existing builder or embedded bound query |
| 303 | [admin/localization/transfers.blood](../admin/localization/transfers.blood) | `view` | 113 | Migrated | Select on transfers |
| 304 | [admin/localization/translations.blood](../admin/localization/translations.blood) | `list` | 110 | Migrated | Select on translations |
| 305 | [admin/localization/translations.blood](../admin/localization/translations.blood) | `get` | 121 | Migrated | Select on translations |
| 306 | [admin/localization/translations.blood](../admin/localization/translations.blood) | `create` | 134 | Migrated | Insert on translations |
| 307 | [admin/localization/translations.blood](../admin/localization/translations.blood) | `update` | 150 | Migrated | Update on translations |
| 308 | [admin/localization/translations.blood](../admin/localization/translations.blood) | `remove` | 164 | Migrated | Delete on translations |
| 309 | [admin/operations/aftersales.blood](../admin/operations/aftersales.blood) | `change` | 98 | Composed | Common table expression |
| 310 | [admin/operations/claims.blood](../admin/operations/claims.blood) | `list` | 52 | Existing | Existing builder or embedded bound query |
| 311 | [admin/operations/claims.blood](../admin/operations/claims.blood) | `get` | 63 | Migrated | Select on claims |
| 312 | [admin/operations/claims.blood](../admin/operations/claims.blood) | `create` | 84 | Composed | Insert from a source row in one snapshot |
| 313 | [admin/operations/exchanges.blood](../admin/operations/exchanges.blood) | `list` | 74 | Existing | Existing builder or embedded bound query |
| 314 | [admin/operations/exchanges.blood](../admin/operations/exchanges.blood) | `get` | 85 | Migrated | Select on exchanges |
| 315 | [admin/operations/exchanges.blood](../admin/operations/exchanges.blood) | `create` | 111 | Composed | Set operation over expanded input |
| 316 | [admin/operations/orderactions.blood](../admin/operations/orderactions.blood) | `preview` | 85 | Migrated | Select on edits |
| 317 | [admin/operations/orderactions.blood](../admin/operations/orderactions.blood) | `stage` | 101 | Composed | Database function |
| 318 | [admin/operations/orderactions.blood](../admin/operations/orderactions.blood) | `turn` | 141 | Composed | Database function |
| 319 | [admin/operations/orderops.blood](../admin/operations/orderops.blood) | `held` | 220 | Migrated | Select on orders |
| 320 | [admin/operations/orderops.blood](../admin/operations/orderops.blood) | `shown` | 246 | Composed | JSON aggregation |
| 321 | [admin/operations/orderops.blood](../admin/operations/orderops.blood) | `update` | 279 | Migrated | Update on orders |
| 322 | [admin/operations/orderops.blood](../admin/operations/orderops.blood) | `archive` | 303 | Migrated | Update on orders |
| 323 | [admin/operations/orderops.blood](../admin/operations/orderops.blood) | `complete` | 319 | Migrated | Update on orders |
| 324 | [admin/operations/orderops.blood](../admin/operations/orderops.blood) | `credit` | 338 | Composed | Common table expression |
| 325 | [admin/operations/orderowner.blood](../admin/operations/orderowner.blood) | `hold` | 164 | Existing | Existing builder or embedded bound query |
| 326 | [admin/operations/orderowner.blood](../admin/operations/orderowner.blood) | `file` | 180 | Composed | Transfer conflict update |
| 327 | [admin/operations/orderowner.blood](../admin/operations/orderowner.blood) | `file` | 198 | Composed | Conditional or merged JSON values in the write |
| 328 | [admin/operations/orderowner.blood](../admin/operations/orderowner.blood) | `close` | 226 | Existing | Existing builder or embedded bound query |
| 329 | [admin/operations/orderowner.blood](../admin/operations/orderowner.blood) | `view` | 238 | Composed | Joined query |
| 330 | [admin/operations/orderowner.blood](../admin/operations/orderowner.blood) | `handed` | 293 | Migrated | Select on customers |
| 331 | [admin/orders/draft_commands.blood](../admin/orders/draft_commands.blood) | `edit_draft` | 32 | Composed | Database function |
| 332 | [admin/orders/draft_commands.blood](../admin/orders/draft_commands.blood) | `convert_draft` | 47 | Migrated | Select on drafts |
| 333 | [admin/orders/draft_commands.blood](../admin/orders/draft_commands.blood) | `convert_draft` | 62 | Composed | Common table expression |
| 334 | [admin/orders/draft_commands.blood](../admin/orders/draft_commands.blood) | `convert_draft` | 82 | Existing | Existing builder or embedded bound query |
| 335 | [admin/orders/drafts.blood](../admin/orders/drafts.blood) | `list` | 95 | Existing | Existing builder or embedded bound query |
| 336 | [admin/orders/drafts.blood](../admin/orders/drafts.blood) | `get` | 108 | Existing | Existing builder or embedded bound query |
| 337 | [admin/orders/drafts.blood](../admin/orders/drafts.blood) | `create` | 126 | Composed | Database function |
| 338 | [admin/orders/drafts.blood](../admin/orders/drafts.blood) | `create` | 137 | Composed | Joined query |
| 339 | [admin/orders/edit.blood](../admin/orders/edit.blood) | `invalidate_quote` | 11 | Existing | Existing builder or embedded bound query |
| 340 | [admin/orders/edit.blood](../admin/orders/edit.blood) | `set_line` | 24 | Existing | Existing builder or embedded bound query |
| 341 | [admin/orders/edit.blood](../admin/orders/edit.blood) | `set_line` | 26 | Composed | Cart eligibility or availability function |
| 342 | [admin/orders/edit.blood](../admin/orders/edit.blood) | `set_line` | 38 | Existing | Existing builder or embedded bound query |
| 343 | [admin/orders/edits.blood](../admin/orders/edits.blood) | `list` | 97 | Existing | Existing builder or embedded bound query |
| 344 | [admin/orders/edits.blood](../admin/orders/edits.blood) | `get` | 109 | Existing | Existing builder or embedded bound query |
| 345 | [admin/orders/edits.blood](../admin/orders/edits.blood) | `create` | 134 | Existing | Existing builder or embedded bound query |
| 346 | [admin/orders/edits.blood](../admin/orders/edits.blood) | `confirm` | 148 | Composed | Common table expression |
| 347 | [admin/orders/edits.blood](../admin/orders/edits.blood) | `remove` | 167 | Migrated | Delete on edits |
| 348 | [admin/orders/orderchanges.blood](../admin/orders/orderchanges.blood) | `list` | 35 | Existing | Existing builder or embedded bound query |
| 349 | [admin/orders/orderchanges.blood](../admin/orders/orderchanges.blood) | `get` | 48 | Existing | Existing builder or embedded bound query |
| 350 | [admin/orders/orderpreview.blood](../admin/orders/orderpreview.blood) | `run` | 17 | Existing | Existing builder or embedded bound query |
| 351 | [admin/orders/orderread.blood](../admin/orders/orderread.blood) | `changes` | 15 | Existing | Existing builder or embedded bound query |
| 352 | [admin/orders/orderread.blood](../admin/orders/orderread.blood) | `line_items` | 32 | Existing | Existing builder or embedded bound query |
| 353 | [admin/orders/orders.blood](../admin/orders/orders.blood) | `get` | 18 | Existing | Existing builder or embedded bound query |
| 354 | [admin/orders/ordershipping.blood](../admin/orders/ordershipping.blood) | `available` | 11 | Existing | Existing builder or embedded bound query |
| 355 | [admin/payments/credit.blood](../admin/payments/credit.blood) | `resolve` | 79 | Existing | Existing builder or embedded bound query |
| 356 | [admin/payments/credit.blood](../admin/payments/credit.blood) | `list` | 100 | Existing | Existing builder or embedded bound query |
| 357 | [admin/payments/credit.blood](../admin/payments/credit.blood) | `issue` | 138 | Existing | Existing builder or embedded bound query |
| 358 | [admin/payments/credit.blood](../admin/payments/credit.blood) | `issue` | 150 | Composed | Atomic balance or stock arithmetic with bound amounts |
| 359 | [admin/payments/credit.blood](../admin/payments/credit.blood) | `issue` | 164 | Existing | Existing builder or embedded bound query |
| 360 | [admin/payments/payadmin.blood](../admin/payments/payadmin.blood) | `collection` | 116 | Composed | Joined query |
| 361 | [admin/payments/payadmin.blood](../admin/payments/payadmin.blood) | `collect` | 187 | Composed | Joined query |
| 362 | [admin/payments/payadmin.blood](../admin/payments/payadmin.blood) | `collect` | 211 | Composed | Joined query |
| 363 | [admin/payments/payadmin.blood](../admin/payments/payadmin.blood) | `promise` | 247 | Composed | Insert from a source row in one snapshot |
| 364 | [admin/payments/payadmin.blood](../admin/payments/payadmin.blood) | `session` | 268 | Composed | Joined query |
| 365 | [admin/payments/payadmin.blood](../admin/payments/payadmin.blood) | `settle` | 340 | Composed | Joined query |
| 366 | [admin/payments/payadmin.blood](../admin/payments/payadmin.blood) | `settle` | 382 | Composed | Joined query |
| 367 | [admin/payments/payadmin.blood](../admin/payments/payadmin.blood) | `withdraw` | 407 | Composed | Correlated payment state check |
| 368 | [admin/payments/payadmin.blood](../admin/payments/payadmin.blood) | `withdraw` | 421 | Composed | Related-row guard in the mutation |
| 369 | [admin/payments/payadmin.blood](../admin/payments/payadmin.blood) | `authorize` | 448 | Composed | Joined query |
| 370 | [admin/payments/payadmin.blood](../admin/payments/payadmin.blood) | `authorize` | 473 | Composed | Joined query |
| 371 | [admin/payments/payadmin.blood](../admin/payments/payadmin.blood) | `authorize` | 489 | Composed | Joined query |
| 372 | [admin/payments/payadmin.blood](../admin/payments/payadmin.blood) | `check_provider` | 594 | Existing | Existing builder or embedded bound query |
| 373 | [admin/payments/payadmin.blood](../admin/payments/payadmin.blood) | `check_provider` | 616 | Existing | Existing builder or embedded bound query |
| 374 | [admin/payments/payadmin.blood](../admin/payments/payadmin.blood) | `check_provider` | 625 | Existing | Existing builder or embedded bound query |
| 375 | [admin/payments/payadmin.blood](../admin/payments/payadmin.blood) | `check_provider` | 628 | Migrated | Select on pending_orders |
| 376 | [admin/payments/paymentadmin.blood](../admin/payments/paymentadmin.blood) | `list` | 36 | Composed | Joined query |
| 377 | [admin/payments/paymentadmin.blood](../admin/payments/paymentadmin.blood) | `get` | 58 | Composed | Joined query |
| 378 | [admin/payments/paymentadmin.blood](../admin/payments/paymentadmin.blood) | `capture` | 112 | Composed | Joined query |
| 379 | [admin/payments/paymentadmin.blood](../admin/payments/paymentadmin.blood) | `capture` | 155 | Composed | Joined query |
| 380 | [admin/payments/paymentrefund.blood](../admin/payments/paymentrefund.blood) | `refund` | 65 | Existing | Existing builder or embedded bound query |
| 381 | [admin/payments/payments.blood](../admin/payments/payments.blood) | `create` | 74 | Migrated | Select on carts |
| 382 | [admin/payments/payments.blood](../admin/payments/payments.blood) | `create` | 94 | Composed | Insert from a source row in one snapshot |
| 383 | [admin/payments/payments.blood](../admin/payments/payments.blood) | `create` | 103 | Composed | Joined query |
| 384 | [admin/payments/payments.blood](../admin/payments/payments.blood) | `session` | 138 | Composed | Joined query |
| 385 | [admin/payments/payments.blood](../admin/payments/payments.blood) | `session` | 157 | Composed | Partial unique index conflict predicate |
| 386 | [admin/payments/payments.blood](../admin/payments/payments.blood) | `session` | 165 | Composed | Joined query |
| 387 | [admin/payments/sessiondata.blood](../admin/payments/sessiondata.blood) | `disabled_region` | 28 | Existing | Existing builder or embedded bound query |
| 388 | [admin/payments/sessiondata.blood](../admin/payments/sessiondata.blood) | `disabled_region` | 31 | Migrated | Select on carts |
| 389 | [admin/payments/sessiondata.blood](../admin/payments/sessiondata.blood) | `disabled_region` | 38 | Composed | Joined query |
| 390 | [admin/payments/sessiondata.blood](../admin/payments/sessiondata.blood) | `disabled_region` | 55 | Existing | Existing builder or embedded bound query |
| 391 | [admin/payments/sessiondata.blood](../admin/payments/sessiondata.blood) | `update` | 75 | Existing | Existing builder or embedded bound query |
| 392 | [admin/payments/sessiondata.blood](../admin/payments/sessiondata.blood) | `update` | 86 | Composed | Conditional or merged JSON values in the write |
| 393 | [admin/payments/sessiondata.blood](../admin/payments/sessiondata.blood) | `replace_pending` | 116 | Existing | Existing builder or embedded bound query |
| 394 | [admin/payments/sessiondata.blood](../admin/payments/sessiondata.blood) | `replace_pending` | 126 | Existing | Existing builder or embedded bound query |
| 395 | [admin/payments/sessiondata.blood](../admin/payments/sessiondata.blood) | `replace_pending` | 130 | Composed | Correlated payment state check |
| 396 | [admin/payments/sessiondata.blood](../admin/payments/sessiondata.blood) | `replace_pending` | 151 | Existing | Existing builder or embedded bound query |
| 397 | [admin/pricing/pricebatch.blood](../admin/pricing/pricebatch.blood) | `read` | 181 | Composed | Database function |
| 398 | [admin/pricing/pricebatch.blood](../admin/pricing/pricebatch.blood) | `amend` | 194 | Migrated | Update on pricelists |
| 399 | [admin/pricing/pricebatch.blood](../admin/pricing/pricebatch.blood) | `retire` | 215 | Existing | Existing builder or embedded bound query |
| 400 | [admin/pricing/pricebatch.blood](../admin/pricing/pricebatch.blood) | `applied` | 225 | Composed | Database function |
| 401 | [admin/pricing/pricebatch.blood](../admin/pricing/pricebatch.blood) | `replied` | 240 | Composed | Set operation over expanded input |
| 402 | [admin/pricing/priceedit.blood](../admin/pricing/priceedit.blood) | `update` | 24 | Migrated | Update on price_rules |
| 403 | [admin/pricing/priceedit.blood](../admin/pricing/priceedit.blood) | `remove` | 49 | Migrated | Delete on price_rules |
| 404 | [admin/pricing/pricelists.blood](../admin/pricing/pricelists.blood) | `list` | 37 | Composed | Joined query |
| 405 | [admin/pricing/pricelists.blood](../admin/pricing/pricelists.blood) | `get` | 53 | Composed | Joined query |
| 406 | [admin/pricing/pricelists.blood](../admin/pricing/pricelists.blood) | `create` | 73 | Composed | Database function |
| 407 | [admin/pricing/pricelists.blood](../admin/pricing/pricelists.blood) | `create` | 80 | Composed | Set operation over expanded input |
| 408 | [admin/pricing/pricelists.blood](../admin/pricing/pricelists.blood) | `create` | 86 | Migrated | Insert on pricelists |
| 409 | [admin/pricing/pricelists.blood](../admin/pricing/pricelists.blood) | `create` | 92 | Composed | Set operation over expanded input |
| 410 | [admin/pricing/priceread.blood](../admin/pricing/priceread.blood) | `run` | 14 | Existing | Existing builder or embedded bound query |
| 411 | [admin/pricing/pricerules.blood](../admin/pricing/pricerules.blood) | `list` | 59 | Migrated | Select on price_rules |
| 412 | [admin/pricing/pricerules.blood](../admin/pricing/pricerules.blood) | `get` | 71 | Migrated | Select on price_rules |
| 413 | [admin/pricing/pricerules.blood](../admin/pricing/pricerules.blood) | `create` | 91 | Composed | Database function |
| 414 | [admin/pricing/pricerules.blood](../admin/pricing/pricerules.blood) | `create` | 111 | Existing | Existing builder or embedded bound query |
| 415 | [admin/pricing/pricingprefs.blood](../admin/pricing/pricingprefs.blood) | `list` | 77 | Existing | Existing builder or embedded bound query |
| 416 | [admin/pricing/pricingprefs.blood](../admin/pricing/pricingprefs.blood) | `get` | 90 | Existing | Existing builder or embedded bound query |
| 417 | [admin/pricing/pricingprefs.blood](../admin/pricing/pricingprefs.blood) | `create` | 106 | Composed | Conditional tax preference write |
| 418 | [admin/pricing/pricingprefs.blood](../admin/pricing/pricingprefs.blood) | `create` | 117 | Migrated | Insert on price_preferences |
| 419 | [admin/pricing/pricingprefs.blood](../admin/pricing/pricingprefs.blood) | `update` | 144 | Existing | Existing builder or embedded bound query |
| 420 | [admin/pricing/pricingprefs.blood](../admin/pricing/pricingprefs.blood) | `update` | 149 | Migrated | Update on price_preferences |
| 421 | [admin/pricing/pricingprefs.blood](../admin/pricing/pricingprefs.blood) | `remove` | 166 | Composed | Common table expression |
| 422 | [admin/products/imagelinks.blood](../admin/products/imagelinks.blood) | `stray_variants` | 98 | Existing | Existing builder or embedded bound query |
| 423 | [admin/products/imagelinks.blood](../admin/products/imagelinks.blood) | `stray_images` | 114 | Existing | Existing builder or embedded bound query |
| 424 | [admin/products/imagelinks.blood](../admin/products/imagelinks.blood) | `reaches_image` | 155 | Existing | Existing builder or embedded bound query |
| 425 | [admin/products/imagelinks.blood](../admin/products/imagelinks.blood) | `shows_variant` | 183 | Existing | Existing builder or embedded bound query |
| 426 | [admin/products/imagelinks.blood](../admin/products/imagelinks.blood) | `image_to_variants` | 214 | Composed | Common table expression |
| 427 | [admin/products/imagelinks.blood](../admin/products/imagelinks.blood) | `variant_to_images` | 246 | Composed | Common table expression |
| 428 | [admin/products/itemwrite.blood](../admin/products/itemwrite.blood) | `edit` | 26 | Existing | Existing builder or embedded bound query |
| 429 | [admin/products/itemwrite.blood](../admin/products/itemwrite.blood) | `register` | 43 | Migrated | Insert on products |
| 430 | [admin/products/optionbatch.blood](../admin/products/optionbatch.blood) | `filed` | 221 | Existing | Existing builder or embedded bound query |
| 431 | [admin/products/optionbatch.blood](../admin/products/optionbatch.blood) | `define` | 233 | Migrated | Insert on option_defs |
| 432 | [admin/products/optionbatch.blood](../admin/products/optionbatch.blood) | `define` | 241 | Composed | Set operation over expanded input |
| 433 | [admin/products/optionbatch.blood](../admin/products/optionbatch.blood) | `read` | 253 | Composed | JSON aggregation |
| 434 | [admin/products/optionbatch.blood](../admin/products/optionbatch.blood) | `shelf` | 271 | Composed | Joined query |
| 435 | [admin/products/optionbatch.blood](../admin/products/optionbatch.blood) | `apply` | 314 | Composed | Set operation over expanded input |
| 436 | [admin/products/optionbatch.blood](../admin/products/optionbatch.blood) | `apply` | 320 | Composed | Set operation over expanded input |
| 437 | [admin/products/optionbatch.blood](../admin/products/optionbatch.blood) | `revise` | 473 | Composed | Database function |
| 438 | [admin/products/optionread.blood](../admin/products/optionread.blood) | `list` | 10 | Existing | Existing builder or embedded bound query |
| 439 | [admin/products/optionread.blood](../admin/products/optionread.blood) | `get` | 21 | Migrated | Select on product_options |
| 440 | [admin/products/optionread.blood](../admin/products/optionread.blood) | `values` | 36 | Existing | Existing builder or embedded bound query |
| 441 | [admin/products/optionread.blood](../admin/products/optionread.blood) | `value` | 48 | Composed | Joined query |
| 442 | [admin/products/optionread.blood](../admin/products/optionread.blood) | `product` | 60 | Composed | Joined query |
| 443 | [admin/products/productgroups.blood](../admin/products/productgroups.blood) | `products` | 88 | Composed | JSON aggregation |
| 444 | [admin/products/productgroups.blood](../admin/products/productgroups.blood) | `apply` | 117 | Migrated | Select on taxonomy |
| 445 | [admin/products/productgroups.blood](../admin/products/productgroups.blood) | `apply` | 121 | Migrated | Select on products |
| 446 | [admin/products/productgroups.blood](../admin/products/productgroups.blood) | `apply` | 127 | Composed | Set operation over expanded input |
| 447 | [admin/products/productgroups.blood](../admin/products/productgroups.blood) | `apply` | 139 | Composed | Set operation over expanded input |
| 448 | [admin/products/productgroups.blood](../admin/products/productgroups.blood) | `apply` | 146 | Composed | Set operation over expanded input |
| 449 | [admin/products/productimport.blood](../admin/products/productimport.blood) | `stored` | 230 | Migrated | Select on artifacts |
| 450 | [admin/products/productimport.blood](../admin/products/productimport.blood) | `stage` | 468 | Composed | Common table expression |
| 451 | [admin/products/productimport.blood](../admin/products/productimport.blood) | `confirm` | 509 | Migrated | Select on product_imports |
| 452 | [admin/products/productimport.blood](../admin/products/productimport.blood) | `confirm` | 523 | Migrated | Select on product_import_rows |
| 453 | [admin/products/productimport.blood](../admin/products/productimport.blood) | `confirm` | 538 | Composed | Common table expression |
| 454 | [admin/products/productimport.blood](../admin/products/productimport.blood) | `confirm` | 564 | Existing | Existing builder or embedded bound query |
| 455 | [admin/products/productimport.blood](../admin/products/productimport.blood) | `confirm` | 566 | Migrated | Update on product_imports |
| 456 | [admin/products/products.blood](../admin/products/products.blood) | `list` | 9 | Existing | Existing builder or embedded bound query |
| 457 | [admin/products/products.blood](../admin/products/products.blood) | `list` | 17 | Existing | Existing builder or embedded bound query |
| 458 | [admin/products/products.blood](../admin/products/products.blood) | `get` | 33 | Existing | Existing builder or embedded bound query |
| 459 | [admin/regions/regions.blood](../admin/regions/regions.blood) | `registry` | 112 | Existing | Existing builder or embedded bound query |
| 460 | [admin/regions/regionsadmin.blood](../admin/regions/regionsadmin.blood) | `list` | 115 | Existing | Existing builder or embedded bound query |
| 461 | [admin/regions/regionsadmin.blood](../admin/regions/regionsadmin.blood) | `get` | 122 | Existing | Existing builder or embedded bound query |
| 462 | [admin/regions/regionsadmin.blood](../admin/regions/regionsadmin.blood) | `configure` | 132 | Composed | Region JSON validation or field extraction |
| 463 | [admin/regions/regionsadmin.blood](../admin/regions/regionsadmin.blood) | `configure` | 144 | Composed | Region JSON validation or field extraction |
| 464 | [admin/regions/regionsadmin.blood](../admin/regions/regionsadmin.blood) | `configure` | 151 | Composed | Conditional or merged JSON values in the write |
| 465 | [admin/regions/regionsadmin.blood](../admin/regions/regionsadmin.blood) | `configure` | 159 | Composed | Conditional tax preference write |
| 466 | [admin/regions/regionsadmin.blood](../admin/regions/regionsadmin.blood) | `configure` | 174 | Existing | Existing builder or embedded bound query |
| 467 | [admin/regions/regionsadmin.blood](../admin/regions/regionsadmin.blood) | `create` | 207 | Migrated | Insert on regions |
| 468 | [admin/regions/regionsadmin.blood](../admin/regions/regionsadmin.blood) | `update` | 233 | Existing | Existing builder or embedded bound query |
| 469 | [admin/regions/regionsadmin.blood](../admin/regions/regionsadmin.blood) | `remove` | 241 | Migrated | Delete on regions |
| 470 | [admin/regions/zoneread.blood](../admin/regions/zoneread.blood) | `zone` | 22 | Migrated | Scoped zone update, retaining insert from warehouse |
| 471 | [admin/regions/zoneread.blood](../admin/regions/zoneread.blood) | `zone` | 34 | Migrated | Delete on service_zones |
| 472 | [admin/regions/zoneread.blood](../admin/regions/zoneread.blood) | `zone` | 40 | Migrated | Select on service_zones |
| 473 | [admin/regions/zones.blood](../admin/regions/zones.blood) | `list` | 22 | Existing | Existing builder or embedded bound query |
| 474 | [admin/regions/zones.blood](../admin/regions/zones.blood) | `get` | 32 | Migrated | Select on zones |
| 475 | [admin/regions/zones.blood](../admin/regions/zones.blood) | `create` | 47 | Migrated | Insert on zones |
| 476 | [admin/returns/reasonedit.blood](../admin/returns/reasonedit.blood) | `update` | 48 | Migrated | Select on reasons |
| 477 | [admin/returns/reasonedit.blood](../admin/returns/reasonedit.blood) | `update` | 53 | Migrated | Update on reasons |
| 478 | [admin/returns/reasonedit.blood](../admin/returns/reasonedit.blood) | `remove` | 74 | Migrated | Update on reasons |
| 479 | [admin/returns/reasons.blood](../admin/returns/reasons.blood) | `list` | 35 | Migrated | Select on reasons |
| 480 | [admin/returns/reasons.blood](../admin/returns/reasons.blood) | `get` | 44 | Migrated | Select on reasons |
| 481 | [admin/returns/reasons.blood](../admin/returns/reasons.blood) | `create` | 66 | Existing | Existing builder or embedded bound query |
| 482 | [admin/returns/refundreasons.blood](../admin/returns/refundreasons.blood) | `list` | 63 | Migrated | Select on refundreasons |
| 483 | [admin/returns/refundreasons.blood](../admin/returns/refundreasons.blood) | `get` | 75 | Migrated | Select on refundreasons |
| 484 | [admin/returns/refundreasons.blood](../admin/returns/refundreasons.blood) | `create` | 89 | Migrated | Insert on refundreasons |
| 485 | [admin/returns/refundreasons.blood](../admin/returns/refundreasons.blood) | `update` | 104 | Migrated | Update on refundreasons |
| 486 | [admin/returns/refundreasons.blood](../admin/returns/refundreasons.blood) | `remove` | 119 | Migrated | Delete on refundreasons |
| 487 | [admin/returns/refunds.blood](../admin/returns/refunds.blood) | `list` | 115 | Migrated | Select on refunds |
| 488 | [admin/returns/refunds.blood](../admin/returns/refunds.blood) | `get` | 127 | Migrated | Select on refunds |
| 489 | [admin/returns/refunds.blood](../admin/returns/refunds.blood) | `apply_refund` | 174 | Composed | Joined query |
| 490 | [admin/returns/refunds.blood](../admin/returns/refunds.blood) | `apply_refund` | 202 | Existing | Existing builder or embedded bound query |
| 491 | [admin/returns/returnadmin.blood](../admin/returns/returnadmin.blood) | `list` | 18 | Migrated | Select on returns |
| 492 | [admin/returns/returnadmin.blood](../admin/returns/returnadmin.blood) | `get` | 31 | Migrated | Select on returns |
| 493 | [admin/returns/returnadmin.blood](../admin/returns/returnadmin.blood) | `cancel` | 52 | Migrated | Delete on returns |
| 494 | [admin/returns/returnadmin.blood](../admin/returns/returnadmin.blood) | `options` | 67 | Composed | Database function |
| 495 | [admin/returns/returnadmin.blood](../admin/returns/returnadmin.blood) | `create` | 79 | Composed | Common table expression |
| 496 | [admin/returns/returnadmin.blood](../admin/returns/returnadmin.blood) | `transition` | 106 | Composed | Common table expression |
| 497 | [admin/returns/returnadmin.blood](../admin/returns/returnadmin.blood) | `transition` | 128 | Composed | Common table expression |
| 498 | [admin/returns/returns.blood](../admin/returns/returns.blood) | `create` | 40 | Migrated | Typed insert targeting the live-order partial index, then tenant-scoped read-back |
| 499 | [admin/returns/returns.blood](../admin/returns/returns.blood) | `approve` | 65 | Migrated | Update on returns |
| 500 | [admin/server.blood](../admin/server.blood) | `transact` | 404 | Composed | Insert from a source row in one snapshot |
| 501 | [admin/shipping/delivery.blood](../admin/shipping/delivery.blood) | `recalculate` | 5 | Migrated | Select on carts |
| 502 | [admin/shipping/profileedit.blood](../admin/shipping/profileedit.blood) | `update` | 26 | Migrated | Update on shipping_profiles |
| 503 | [admin/shipping/profileedit.blood](../admin/shipping/profileedit.blood) | `remove` | 51 | Migrated | Tenant-scoped soft delete of a live, named shipping profile |
| 504 | [admin/shipping/profiles.blood](../admin/shipping/profiles.blood) | `list` | 80 | Existing | Existing builder or embedded bound query |
| 505 | [admin/shipping/profiles.blood](../admin/shipping/profiles.blood) | `get` | 92 | Existing | Existing builder or embedded bound query |
| 506 | [admin/shipping/profiles.blood](../admin/shipping/profiles.blood) | `create` | 103 | Migrated | Insert on shipping_profiles |
| 507 | [admin/shipping/shippingadmin.blood](../admin/shipping/shippingadmin.blood) | `list` | 62 | Migrated | Select on shipping_options |
| 508 | [admin/shipping/shippingadmin.blood](../admin/shipping/shippingadmin.blood) | `get` | 74 | Migrated | Select on shipping_options |
| 509 | [admin/shipping/shippingadmin.blood](../admin/shipping/shippingadmin.blood) | `create` | 90 | Migrated | Insert on shipping_options |
| 510 | [admin/shipping/shippingadmin.blood](../admin/shipping/shippingadmin.blood) | `update` | 109 | Migrated | Update on shipping_options |
| 511 | [admin/shipping/shippingadmin.blood](../admin/shipping/shippingadmin.blood) | `remove` | 126 | Migrated | Delete on shipping_options |
| 512 | [admin/shipping/shippingrules.blood](../admin/shipping/shippingrules.blood) | `survey` | 301 | Composed | Common table expression |
| 513 | [admin/shipping/shippingrules.blood](../admin/shipping/shippingrules.blood) | `filed` | 339 | Composed | Common table expression |
| 514 | [admin/shipping/shippingrules.blood](../admin/shipping/shippingrules.blood) | `restated` | 360 | Composed | Common table expression |
| 515 | [admin/shipping/shippingrules.blood](../admin/shipping/shippingrules.blood) | `withdrawn` | 378 | Composed | Common table expression |
| 516 | [admin/shipping/shippingtypes.blood](../admin/shipping/shippingtypes.blood) | `list` | 65 | Migrated | Select on shippingtypes |
| 517 | [admin/shipping/shippingtypes.blood](../admin/shipping/shippingtypes.blood) | `get` | 76 | Migrated | Select on shippingtypes |
| 518 | [admin/shipping/shippingtypes.blood](../admin/shipping/shippingtypes.blood) | `create` | 89 | Migrated | Insert on shippingtypes |
| 519 | [admin/shipping/shippingtypes.blood](../admin/shipping/shippingtypes.blood) | `update` | 106 | Migrated | Update on shippingtypes |
| 520 | [admin/shipping/shippingtypes.blood](../admin/shipping/shippingtypes.blood) | `remove` | 120 | Migrated | Delete on shippingtypes |
| 521 | [admin/tax/taxedit.blood](../admin/tax/taxedit.blood) | `holds` | 26 | Existing | Existing builder or embedded bound query |
| 522 | [admin/tax/taxedit.blood](../admin/tax/taxedit.blood) | `update` | 44 | Composed | Common table expression |
| 523 | [admin/tax/taxedit.blood](../admin/tax/taxedit.blood) | `update` | 58 | Composed | Nullable taxonomy values and computed fields |
| 524 | [admin/tax/taxedit.blood](../admin/tax/taxedit.blood) | `remove` | 91 | Composed | Related-row guard in the mutation |
| 525 | [admin/tax/taxrates.blood](../admin/tax/taxrates.blood) | `list` | 90 | Existing | Existing builder or embedded bound query |
| 526 | [admin/tax/taxrates.blood](../admin/tax/taxrates.blood) | `get` | 105 | Existing | Existing builder or embedded bound query |
| 527 | [admin/tax/taxrates.blood](../admin/tax/taxrates.blood) | `create` | 133 | Existing | Existing builder or embedded bound query |
| 528 | [admin/tax/taxrates.blood](../admin/tax/taxrates.blood) | `update` | 163 | Existing | Existing builder or embedded bound query |
| 529 | [admin/tax/taxrates.blood](../admin/tax/taxrates.blood) | `remove` | 178 | Existing | Existing builder or embedded bound query |
| 530 | [admin/tax/taxrules.blood](../admin/tax/taxrules.blood) | `render` | 85 | Existing | Existing builder or embedded bound query |
| 531 | [admin/tax/taxrules.blood](../admin/tax/taxrules.blood) | `attach` | 122 | Existing | Existing builder or embedded bound query |
| 532 | [admin/tax/taxrules.blood](../admin/tax/taxrules.blood) | `attach` | 131 | Existing | Existing builder or embedded bound query |
| 533 | [admin/tax/taxrules.blood](../admin/tax/taxrules.blood) | `detach` | 154 | Existing | Existing builder or embedded bound query |
| 534 | [admin/tax/taxrules.blood](../admin/tax/taxrules.blood) | `forget` | 165 | Migrated | Delete on zones |
| 535 | [admin/tax/taxwrite.blood](../admin/tax/taxwrite.blood) | `run` | 53 | Composed | Related-row guard in the mutation |
| 536 | [admin/variants/variantbatch.blood](../admin/variants/variantbatch.blood) | `run` | 267 | Composed | Database function |
| 537 | [admin/variants/variantlinks.blood](../admin/variants/variantlinks.blood) | `document` | 187 | Existing | Existing builder or embedded bound query |
| 538 | [admin/variants/variantlinks.blood](../admin/variants/variantlinks.blood) | `hold` | 215 | Existing | Existing builder or embedded bound query |
| 539 | [admin/variants/variantlinks.blood](../admin/variants/variantlinks.blood) | `scarce` | 224 | Composed | Set operation over expanded input |
| 540 | [admin/variants/variantlinks.blood](../admin/variants/variantlinks.blood) | `linked` | 236 | Composed | Set operation over expanded input |
| 541 | [admin/variants/variantlinks.blood](../admin/variants/variantlinks.blood) | `draw` | 264 | Existing | Existing builder or embedded bound query |
| 542 | [admin/variants/variantlinks.blood](../admin/variants/variantlinks.blood) | `settle` | 285 | Existing | Existing builder or embedded bound query |
| 543 | [admin/variants/variantlinks.blood](../admin/variants/variantlinks.blood) | `dismiss` | 304 | Existing | Existing builder or embedded bound query |
| 544 | [admin/variants/variantlinks.blood](../admin/variants/variantlinks.blood) | `apply` | 316 | Composed | Common table expression |
| 545 | [admin/variants/variantlinks.blood](../admin/variants/variantlinks.blood) | `apply` | 332 | Composed | Common table expression |
| 546 | [admin/variants/variantlinks.blood](../admin/variants/variantlinks.blood) | `apply` | 347 | Composed | Common table expression |
| 547 | [admin/variants/variantread.blood](../admin/variants/variantread.blood) | `list` | 25 | Existing | Existing builder or embedded bound query |
| 548 | [admin/variants/variantread.blood](../admin/variants/variantread.blood) | `get` | 51 | Existing | Existing builder or embedded bound query |
| 549 | [admin/variants/variantread.blood](../admin/variants/variantread.blood) | `all` | 70 | Existing | Existing builder or embedded bound query |
| 550 | [admin/variants/variants.blood](../admin/variants/variants.blood) | `list` | 90 | Existing | Existing builder or embedded bound query |
| 551 | [admin/variants/variants.blood](../admin/variants/variants.blood) | `create` | 122 | Migrated | Select on variants |
| 552 | [admin/variants/variants.blood](../admin/variants/variants.blood) | `create` | 133 | Existing | Existing builder or embedded bound query |
| 553 | [admin/variants/variants.blood](../admin/variants/variants.blood) | `create` | 135 | Migrated | Insert on variants |
| 554 | [admin/variants/variantstore.blood](../admin/variants/variantstore.blood) | `run` | 41 | Existing | Existing builder or embedded bound query |
| 555 | [admin/variants/variantwrite.blood](../admin/variants/variantwrite.blood) | `update` | 94 | Existing | Existing builder or embedded bound query |
| 556 | [admin/variants/variantwrite.blood](../admin/variants/variantwrite.blood) | `update` | 101 | Composed | Related-row guard in the mutation |
| 557 | [admin/variants/variantwrite.blood](../admin/variants/variantwrite.blood) | `update` | 120 | Existing | Existing builder or embedded bound query |
| 558 | [admin/variants/variantwrite.blood](../admin/variants/variantwrite.blood) | `remove` | 130 | Migrated | Delete on variants |
| 559 | [storefront/qualification.blood](../storefront/qualification.blood) | `main` | 22 | Fixture | Storefront qualification or fixture |
| 560 | [storefront/qualification.blood](../storefront/qualification.blood) | `main` | 49 | Fixture | Storefront qualification or fixture |
| 561 | [storefront/qualification.blood](../storefront/qualification.blood) | `main` | 64 | Fixture | Storefront qualification or fixture |
| 562 | [storefront/qualification.blood](../storefront/qualification.blood) | `main` | 68 | Fixture | Storefront qualification or fixture |
| 563 | [storefront/qualification.blood](../storefront/qualification.blood) | `main` | 76 | Fixture | Storefront qualification or fixture |
| 564 | [storefront/qualification.blood](../storefront/qualification.blood) | `main` | 82 | Fixture | Storefront qualification or fixture |
| 565 | [storefront/qualification.blood](../storefront/qualification.blood) | `interrupt` | 94 | Fixture | Storefront qualification or fixture |
| 566 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_undo` | 101 | Fixture | Storefront qualification or fixture |
| 567 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_undo` | 105 | Fixture | Storefront qualification or fixture |
| 568 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_undo` | 113 | Fixture | Storefront qualification or fixture |
| 569 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_undo` | 116 | Fixture | Storefront qualification or fixture |
| 570 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_undo` | 119 | Fixture | Storefront qualification or fixture |
| 571 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_undo` | 121 | Fixture | Storefront qualification or fixture |
| 572 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_undo` | 127 | Fixture | Storefront qualification or fixture |
| 573 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_undo` | 128 | Fixture | Storefront qualification or fixture |
| 574 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_undo` | 130 | Fixture | Storefront qualification or fixture |
| 575 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_undo` | 132 | Fixture | Storefront qualification or fixture |
| 576 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_order` | 145 | Fixture | Storefront qualification or fixture |
| 577 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_order` | 149 | Fixture | Storefront qualification or fixture |
| 578 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_order` | 162 | Fixture | Storefront qualification or fixture |
| 579 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_order` | 165 | Fixture | Storefront qualification or fixture |
| 580 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_order` | 168 | Fixture | Storefront qualification or fixture |
| 581 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_order` | 171 | Fixture | Storefront qualification or fixture |
| 582 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_order` | 173 | Fixture | Storefront qualification or fixture |
| 583 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_order` | 176 | Fixture | Storefront qualification or fixture |
| 584 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_order` | 179 | Fixture | Storefront qualification or fixture |
| 585 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_order` | 181 | Fixture | Storefront qualification or fixture |
| 586 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_order` | 183 | Fixture | Storefront qualification or fixture |
| 587 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_order` | 185 | Fixture | Storefront qualification or fixture |
| 588 | [storefront/qualification.blood](../storefront/qualification.blood) | `check_order` | 189 | Fixture | Storefront qualification or fixture |

## Database scripts

Migration definitions, grants, fixture data and independent verification stay in PostgreSQL. Each function or procedural block counts once. The numbers after each PostgreSQL statement type give the starting lines. The [runner](../run.sh) also creates the shop and worker roles at lines 43 and 61.

| File | Statements | Types and lines |
|---|---:|---|
| [admin/migrations/00-09/01_catalog.sql](../admin/migrations/00-09/01_catalog.sql) | 6 | VariableSet 6 · CreateSchema 8 · Create 10, 20, 33 · Index 47 |
| [admin/migrations/00-09/02_orders.sql](../admin/migrations/00-09/02_orders.sql) | 7 | VariableSet 9 · Create 15, 35, 46, 57 · Index 67, 68 |
| [admin/migrations/00-09/03_customers.sql](../admin/migrations/00-09/03_customers.sql) | 3 | VariableSet 6 · Create 16 · Index 33 |
| [admin/migrations/00-09/04_addresses.sql](../admin/migrations/00-09/04_addresses.sql) | 3 | VariableSet 7 · Create 26 · Index 59 |
| [admin/migrations/00-09/05_taxonomy.sql](../admin/migrations/00-09/05_taxonomy.sql) | 3 | VariableSet 9 · Create 22 · Index 60 |
| [admin/migrations/00-09/06_returns.sql](../admin/migrations/00-09/06_returns.sql) | 2 | VariableSet 5 · Create 13 |
| [admin/migrations/00-09/07_payments.sql](../admin/migrations/00-09/07_payments.sql) | 3 | VariableSet 9 · Create 21, 42 |
| [admin/migrations/00-09/08_contact.sql](../admin/migrations/00-09/08_contact.sql) | 2 | VariableSet 8 · AlterTable 30 |
| [admin/migrations/00-09/09_reasons.sql](../admin/migrations/00-09/09_reasons.sql) | 2 | VariableSet 6 · Create 12 |
| [admin/migrations/10-19/10_locales.sql](../admin/migrations/10-19/10_locales.sql) | 2 | VariableSet 5 · Create 15 |
| [admin/migrations/10-19/11_transfers.sql](../admin/migrations/10-19/11_transfers.sql) | 2 | VariableSet 7 · Create 23 |
| [admin/migrations/10-19/12_credit.sql](../admin/migrations/10-19/12_credit.sql) | 4 | VariableSet 7 · Create 21, 41 · Index 55 |
| [admin/migrations/10-19/13_locations.sql](../admin/migrations/10-19/13_locations.sql) | 2 | VariableSet 6 · Create 25 |
| [admin/migrations/10-19/14_channels.sql](../admin/migrations/10-19/14_channels.sql) | 2 | VariableSet 5 · Create 21 |
| [admin/migrations/10-19/15_groups.sql](../admin/migrations/10-19/15_groups.sql) | 5 | VariableSet 8 · Create 14, 30 · CreateFunction 39, 60 |
| [admin/migrations/10-19/16_pricelists.sql](../admin/migrations/10-19/16_pricelists.sql) | 4 | VariableSet 8 · Create 20, 42 · Index 58 |
| [admin/migrations/10-19/17_variants.sql](../admin/migrations/10-19/17_variants.sql) | 3 | VariableSet 7 · Create 20 · Index 39 |
| [admin/migrations/10-19/18_notifications.sql](../admin/migrations/10-19/18_notifications.sql) | 3 | VariableSet 6 · Create 17 · Index 29 |
| [admin/migrations/10-19/19_campaigns.sql](../admin/migrations/10-19/19_campaigns.sql) | 2 | VariableSet 7 · Create 15 |
| [admin/migrations/20-29/20_claims.sql](../admin/migrations/20-29/20_claims.sql) | 3 | VariableSet 6 · Create 19 · Index 39 |
| [admin/migrations/20-29/21_exchanges.sql](../admin/migrations/20-29/21_exchanges.sql) | 3 | VariableSet 7 · Create 21 · Index 43 |
| [admin/migrations/20-29/22_drafts.sql](../admin/migrations/20-29/22_drafts.sql) | 3 | VariableSet 6 · Create 23 · Index 46 |
| [admin/migrations/20-29/23_refunds.sql](../admin/migrations/20-29/23_refunds.sql) | 3 | VariableSet 6 · Create 21 · Index 41 |
| [admin/migrations/20-29/24_pricerules.sql](../admin/migrations/20-29/24_pricerules.sql) | 2 | VariableSet 8 · Create 21 |
| [admin/migrations/20-29/25_profiles.sql](../admin/migrations/20-29/25_profiles.sql) | 2 | VariableSet 8 · Create 30 |
| [admin/migrations/20-29/26_zones.sql](../admin/migrations/20-29/26_zones.sql) | 2 | VariableSet 6 · Create 11 |
| [admin/migrations/20-29/27_store.sql](../admin/migrations/20-29/27_store.sql) | 3 | AlterTable 1, 3 · View 4 |
| [admin/migrations/20-29/28_critical.sql](../admin/migrations/20-29/28_critical.sql) | 6 | CreateSchema 1 · Create 2, 13 · Insert 8 · Rename 10 · View 11 |
| [admin/migrations/30-39/31_levels.sql](../admin/migrations/30-39/31_levels.sql) | 3 | VariableSet 7 · Create 24 · Index 51 |
| [admin/migrations/30-39/32_reservations.sql](../admin/migrations/30-39/32_reservations.sql) | 3 | VariableSet 8 · Create 38 · Index 56 |
| [admin/migrations/30-39/33_users.sql](../admin/migrations/30-39/33_users.sql) | 2 | VariableSet 8 · Create 32 |
| [admin/migrations/30-39/34_invites.sql](../admin/migrations/30-39/34_invites.sql) | 2 | VariableSet 6 · Create 34 |
| [admin/migrations/30-39/35_stores.sql](../admin/migrations/30-39/35_stores.sql) | 2 | VariableSet 8 · Create 32 |
| [admin/migrations/30-39/36_taxrates.sql](../admin/migrations/30-39/36_taxrates.sql) | 2 | VariableSet 6 · Create 34 |
| [admin/migrations/30-39/37_shippingtypes.sql](../admin/migrations/30-39/37_shippingtypes.sql) | 2 | VariableSet 7 · Create 29 |
| [admin/migrations/30-39/38_refundreasons.sql](../admin/migrations/30-39/38_refundreasons.sql) | 2 | VariableSet 6 · Create 22 |
| [admin/migrations/30-39/39_notes.sql](../admin/migrations/30-39/39_notes.sql) | 3 | VariableSet 6 · Create 24 · Index 40 |
| [admin/migrations/40-49/40_warehouse.sql](../admin/migrations/40-49/40_warehouse.sql) | 2 | VariableSet 7 · Create 30 |
| [admin/migrations/40-49/41_capture.sql](../admin/migrations/40-49/41_capture.sql) | 2 | VariableSet 10 · Create 31 |
| [admin/migrations/40-49/42_translations.sql](../admin/migrations/40-49/42_translations.sql) | 2 | VariableSet 6 · Create 26 |
| [admin/migrations/40-49/43_pricingprefs.sql](../admin/migrations/40-49/43_pricingprefs.sql) | 2 | VariableSet 9 · Create 42 |
| [admin/migrations/40-49/44_edits.sql](../admin/migrations/40-49/44_edits.sql) | 2 | VariableSet 6 · Create 24 |
| [admin/migrations/40-49/45_regions.sql](../admin/migrations/40-49/45_regions.sql) | 2 | VariableSet 6 · Create 32 |
| [admin/migrations/40-49/46_shipping.sql](../admin/migrations/40-49/46_shipping.sql) | 2 | VariableSet 8 · Create 36 |
| [admin/migrations/40-49/47_artifacts.sql](../admin/migrations/40-49/47_artifacts.sql) | 3 | VariableSet 6 · Create 40 · Index 62 |
| [admin/migrations/40-49/48_cataloglinks.sql](../admin/migrations/40-49/48_cataloglinks.sql) | 4 | VariableSet 8 · Create 26 · Index 50, 57 |
| [admin/migrations/40-49/49_channels.sql](../admin/migrations/40-49/49_channels.sql) | 3 | VariableSet 7 · Create 27 · Index 43 |
| [admin/migrations/50-59/50_command_evidence.sql](../admin/migrations/50-59/50_command_evidence.sql) | 6 | AlterTable 2, 4 · CreateFunction 7, 19, 30 · CreateTrig 36 |
| [admin/migrations/50-59/51_campaignlinks.sql](../admin/migrations/50-59/51_campaignlinks.sql) | 3 | VariableSet 8 · Create 33 · Index 50 |
| [admin/migrations/50-59/52_service_zones.sql](../admin/migrations/50-59/52_service_zones.sql) | 1 | Create 1 |
| [admin/migrations/50-59/53_audit_identity.sql](../admin/migrations/50-59/53_audit_identity.sql) | 2 | AlterTable 1 · Index 2 |
| [admin/migrations/50-59/54_after_sales.sql](../admin/migrations/50-59/54_after_sales.sql) | 2 | AlterTable 1, 4 |
| [admin/migrations/50-59/55_actions.sql](../admin/migrations/50-59/55_actions.sql) | 3 | AlterTable 1, 2 · CreateFunction 6 |
| [admin/migrations/50-59/56_admin_returns.sql](../admin/migrations/50-59/56_admin_returns.sql) | 3 | AlterTable 1 · Index 10 · CreateFunction 12 |
| [admin/migrations/50-59/57_draft_edits.sql](../admin/migrations/50-59/57_draft_edits.sql) | 3 | AlterTable 1 · CreateFunction 15, 151 |
| [admin/migrations/50-59/58_products.sql](../admin/migrations/50-59/58_products.sql) | 3 | AlterTable 1 · Create 2 · CreateFunction 10 |
| [admin/migrations/59/59_invite_redemption.sql](../admin/migrations/59/59_invite_redemption.sql) | 2 | AlterTable 1 · Index 2 |
| [admin/migrations/59/59_uploads.sql](../admin/migrations/59/59_uploads.sql) | 2 | Create 1 · Index 12 |
| [admin/migrations/60-69/60_viewconfig.sql](../admin/migrations/60-69/60_viewconfig.sql) | 18 | VariableSet 19 · Create 24, 64 · Index 54, 59 · CreateFunction 81, 88, 104, 139, 161, 171, 186, 220, 244, 266, 303, 381, 401 |
| [admin/migrations/60-69/61_layoutconfig.sql](../admin/migrations/60-69/61_layoutconfig.sql) | 5 | Create 25, 57 · Index 46, 48 · CreateFunction 73 |
| [admin/migrations/60-69/62_labelsadmin.sql](../admin/migrations/60-69/62_labelsadmin.sql) | 3 | VariableSet 5 · Create 23 · Index 45 |
| [admin/migrations/60-69/63_localecfg.sql](../admin/migrations/60-69/63_localecfg.sql) | 3 | VariableSet 6 · CreateFunction 16 · Create 49 |
| [admin/migrations/60-69/64_featureinfo.sql](../admin/migrations/60-69/64_featureinfo.sql) | 8 | Create 22, 46 · CreateFunction 63, 90, 111 · Insert 140, 185, 213 |
| [admin/migrations/60-69/65_fulfillmentcfg.sql](../admin/migrations/60-69/65_fulfillmentcfg.sql) | 10 | VariableSet 8 · Create 20, 35, 61, 82, 108 · Index 77, 95, 124 · CreateFunction 134 |
| [admin/migrations/60-69/66_shippingrules.sql](../admin/migrations/60-69/66_shippingrules.sql) | 4 | VariableSet 8 · Create 31 · Index 58, 66 |
| [admin/migrations/60-69/67_taxrules.sql](../admin/migrations/60-69/67_taxrules.sql) | 2 | VariableSet 5 · Create 34 |
| [admin/migrations/60-69/68_pricebatch.sql](../admin/migrations/60-69/68_pricebatch.sql) | 4 | VariableSet 9 · AlterTable 22 · CreateFunction 36, 61 |
| [admin/migrations/60-69/69_promorules.sql](../admin/migrations/60-69/69_promorules.sql) | 9 | VariableSet 7 · Create 30, 133 · Insert 58 · Index 154 · CreateFunction 169, 231, 260, 308 |
| [admin/migrations/70-79/72_variantlinks.sql](../admin/migrations/70-79/72_variantlinks.sql) | 3 | VariableSet 9 · Create 39 · Index 59 |
| [admin/migrations/70-79/73_variantbatch.sql](../admin/migrations/70-79/73_variantbatch.sql) | 3 | VariableSet 9 · Create 31 · CreateFunction 69 |
| [admin/migrations/70-79/74_optionbatch.sql](../admin/migrations/70-79/74_optionbatch.sql) | 8 | VariableSet 7 · Create 24, 43, 62 · Index 75 · View 83 · AlterTable 97 · CreateFunction 98 |
| [admin/migrations/70-79/75_imagelinks.sql](../admin/migrations/70-79/75_imagelinks.sql) | 3 | VariableSet 9 · Create 34 · Index 65 |
| [admin/migrations/70-79/76_dataexports.sql](../admin/migrations/70-79/76_dataexports.sql) | 4 | VariableSet 7 · CreateFunction 26 · Create 62 · Index 91 |
| [admin/migrations/70-79/77_productimport.sql](../admin/migrations/70-79/77_productimport.sql) | 6 | VariableSet 11 · Create 37, 86 · Index 70, 73, 111 |
| [admin/migrations/70-79/78_indexjobs.sql](../admin/migrations/70-79/78_indexjobs.sql) | 15 | Create 12, 28, 48, 61, 83 · Index 43 · CreateFunction 94, 117, 124, 137, 157, 244, 309, 351 · CreateTrig 112 |
| [admin/migrations/70-79/79_reasonedit.sql](../admin/migrations/70-79/79_reasonedit.sql) | 2 | VariableSet 7 · AlterTable 19 |
| [admin/migrations/80-89/80_eventadmin.sql](../admin/migrations/80-89/80_eventadmin.sql) | 25 | VariableSet 12 · Index 17, 73, 75, 103 · Create 25, 49, 83, 109 · Insert 39 · CreateFunction 123, 147, 157, 168, 188, 228, 249, 264, 282, 310, 318, 347, 357, 390, 557 |
| [admin/migrations/80-89/81_executions.sql](../admin/migrations/80-89/81_executions.sql) | 11 | VariableSet 5 · Create 19, 74, 108, 135 · Index 58, 59, 60, 125, 155, 156 |
| [admin/migrations/80-89/82_fulfilladmin.sql](../admin/migrations/80-89/82_fulfilladmin.sql) | 6 | VariableSet 8 · Create 15 · Index 56 · CreateFunction 68, 122 · CreateTrig 133 |
| [admin/migrations/80-89/83_orderactions.sql](../admin/migrations/80-89/83_orderactions.sql) | 6 | VariableSet 16 · AlterTable 18, 40 · Do 24 · CreateFunction 56 · Grant 375 |
| [admin/migrations/80-89/84_orderops.sql](../admin/migrations/80-89/84_orderops.sql) | 4 | VariableSet 9 · AlterTable 26 · Create 64 · Index 83 |
| [admin/migrations/80-89/85_orderowner.sql](../admin/migrations/80-89/85_orderowner.sql) | 2 | VariableSet 16 · AlterTable 18 |
| [admin/migrations/80-89/86_payadmin.sql](../admin/migrations/80-89/86_payadmin.sql) | 4 | VariableSet 10 · AlterTable 24 · Index 35, 42 |
| [admin/migrations/80-89/87_staffroles.sql](../admin/migrations/80-89/87_staffroles.sql) | 3 | VariableSet 6 · Create 34, 66 |
| [admin/migrations/80-89/88_customerremove.sql](../admin/migrations/80-89/88_customerremove.sql) | 5 | VariableSet 8 · Create 38 · Index 58 · CreateFunction 64 · CreateTrig 70 |
| [admin/migrations/80-89/89_keyadmin.sql](../admin/migrations/80-89/89_keyadmin.sql) | 4 | VariableSet 6 · Create 25, 51 · Index 66 |
| [admin/migrations/90-93/90_review_workflow.sql](../admin/migrations/90-93/90_review_workflow.sql) | 1 | CreateFunction 3 |
| [admin/migrations/90-93/91_user_reset.sql](../admin/migrations/90-93/91_user_reset.sql) | 3 | Create 3 · CreateFunction 14 · Grant 22 |
| [admin/migrations/90-93/92_taxonomy_fields.sql](../admin/migrations/90-93/92_taxonomy_fields.sql) | 6 | AlterTable 1, 4 · Update 3 · CreateFunction 6 · CreateTrig 11 · Index 13 |
| [admin/migrations/90-93/93_category_visibility.sql](../admin/migrations/90-93/93_category_visibility.sql) | 4 | AlterTable 1 · Index 4, 5 · View 9 |
| [admin/migrations/94-96/94_fractional_levels.sql](../admin/migrations/94-96/94_fractional_levels.sql) | 5 | AlterTable 2, 6, 10 · CreateFunction 13, 24 |
| [admin/migrations/94-96/94_quantity_prices.sql](../admin/migrations/94-96/94_quantity_prices.sql) | 9 | Create 2, 17 · Index 16 · CreateFunction 27, 57, 97, 136 · AlterTable 53 · View 131 |
| [admin/migrations/94-96/94_replay.sql](../admin/migrations/94-96/94_replay.sql) | 1 | Create 16 |
| [admin/migrations/94-96/95_session_reversals.sql](../admin/migrations/94-96/95_session_reversals.sql) | 8 | AlterTable 3 · Index 6, 24 · View 8, 26 · Create 13 · CreateFunction 37 · Grant 80 |
| [admin/migrations/94-96/95_store_publication.sql](../admin/migrations/94-96/95_store_publication.sql) | 14 | AlterTable 1, 3 · Create 7 · Update 14 · CreateFunction 16, 27, 30, 51, 66, 100 · CreateTrig 22 · View 33, 42, 88 |
| [admin/migrations/94-96/96_customer_admin.sql](../admin/migrations/94-96/96_customer_admin.sql) | 5 | Index 1, 2 · CreateFunction 4, 39, 50 |
| [admin/migrations/94-96/96_inbox.sql](../admin/migrations/94-96/96_inbox.sql) | 5 | VariableSet 7 · Create 28 · Index 43 · CreateFunction 46 · Grant 64 |
| [admin/migrations/94-96/96_region_providers.sql](../admin/migrations/94-96/96_region_providers.sql) | 10 | AlterTable 1 · Create 2 · View 9, 55 · CreateFunction 18, 34, 71, 88 · Grant 83, 98 |
| [admin/migrations/97-98/97_cart_region.sql](../admin/migrations/97-98/97_cart_region.sql) | 3 | AlterTable 1 · Index 4 · View 6 |
| [admin/migrations/97-98/97_collection_handles.sql](../admin/migrations/97-98/97_collection_handles.sql) | 2 | Index 3 · Do 4 |
| [admin/migrations/97-98/97_currency_catalog.sql](../admin/migrations/97-98/97_currency_catalog.sql) | 2 | Create 3 · Insert 11 |
| [admin/migrations/97-98/97_store_locales.sql](../admin/migrations/97-98/97_store_locales.sql) | 3 | AlterTable 1 · Create 3 · CreateFunction 13 |
| [admin/migrations/97-98/98_admin_regions.sql](../admin/migrations/97-98/98_admin_regions.sql) | 6 | AlterTable 1 · Create 4 · Index 11 · View 12 · CreateFunction 20 · CreateTrig 26 |
| [admin/migrations/97-98/98_cart_lines.sql](../admin/migrations/97-98/98_cart_lines.sql) | 15 | AlterTable 1, 6, 10, 11, 21 · CreateFunction 2, 53, 59, 90, 111, 115 · Index 30 · View 33, 42, 68 |
| [admin/migrations/97-98/98_compensation.sql](../admin/migrations/97-98/98_compensation.sql) | 8 | VariableSet 6 · Index 26, 27, 63 · Create 29, 109 · CreateFunction 70 · CreateTrig 97 |
| [admin/migrations/99/99_country_catalog.sql](../admin/migrations/99/99_country_catalog.sql) | 5 | Create 3 · Insert 10 · AlterTable 262 · View 264, 275 |
| [admin/migrations/99/99_evidence.sql](../admin/migrations/99/99_evidence.sql) | 7 | VariableSet 8 · CreateFunction 24, 131 · Index 62, 117 · Create 64 · CreateTrig 138 |
| [admin/migrations/99/99_inventory_holds.sql](../admin/migrations/99/99_inventory_holds.sql) | 10 | AlterTable 3, 15 · Do 7 · Create 17 · Index 31 · CreateFunction 35, 94, 137 · CreateTrig 117 · View 121 |
| [admin/migrations/99/99_location_addresses.sql](../admin/migrations/99/99_location_addresses.sql) | 4 | AlterTable 2, 18 · CreateFunction 5 · Index 21 |
| [admin/migrations/99/99_location_metadata.sql](../admin/migrations/99/99_location_metadata.sql) | 1 | AlterTable 1 |
| [admin/migrations/99/99_refund_sessions.sql](../admin/migrations/99/99_refund_sessions.sql) | 1 | AlterTable 2 |
| [admin/migrations/99/99_retention.sql](../admin/migrations/99/99_retention.sql) | 26 | Transaction 5, 289 · Lock 6 · Create 8, 37 · Index 63, 275 · Insert 68 · AlterTable 74, 75, 78, 79 · Drop 77 · CreateFunction 87, 102, 130, 220, 276 · CreateTrig 119 · Grant 261, 262, 263, 287, 288 · View 265, 269 |
| [admin/migrations/99/99_tasks.sql](../admin/migrations/99/99_tasks.sql) | 26 | Create 3 · Index 24 · CreateFunction 29, 56, 83, 96, 112, 124, 136, 184 · CreateTrig 121, 131 · AlterFunction 152, 153, 154, 155, 156, 157, 158, 159, 160, 161 · Grant 162, 192 · View 169, 177 |
| [admin/migrations/99/99_z_compensate.sql](../admin/migrations/99/99_z_compensate.sql) | 6 | VariableSet 6 · Create 25 · CreateFunction 48, 157 · CreateTrig 166 · Grant 171 |
| [storefront/sql/admin_seed.sql](../storefront/sql/admin_seed.sql) | 15 | Insert 1, 3, 4, 5, 6, 7, 8, 9, 10, 11 · CreateSeq 15, 16 · Grant 17 · CreateFunction 18 · CreateTrig 30 |
| [storefront/sql/benchmark.sql](../storefront/sql/benchmark.sql) | 1 | Do 1 |
| [storefront/sql/compensate.sql](../storefront/sql/compensate.sql) | 77 | Transaction 9, 75, 79, 111, 114, 138, 142, 165, 169, 204, 209, 227, 231, 268, 273, 302, 307, 345 · CreateRole 10 · Grant 11, 12, 13 · Insert 14, 16, 20, 80, 82, 85, 115, 117, 120, 143, 145, 148, 170, 172, 176, 210, 214, 232, 234, 236, 252, 255, 274, 275, 308, 310, 313 · Do 24, 36, 57, 65, 91, 104, 122, 132, 154, 183, 218, 238, 246, 257, 277, 319, 347 · VariableSet 30, 35 · Update 31, 63, 88, 102, 129, 151, 180, 244, 316 |
| [storefront/sql/delivered.sql](../storefront/sql/delivered.sql) | 2 | Do 1, 11 |
| [storefront/sql/evidence.sql](../storefront/sql/evidence.sql) | 3 | Do 1, 73, 89 |
| [storefront/sql/extension_evidence.sql](../storefront/sql/extension_evidence.sql) | 10 | Do 1, 18, 66 · Transaction 17, 55, 57, 91 · Insert 58, 60, 63 |
| [storefront/sql/restart.sql](../storefront/sql/restart.sql) | 1 | Do 1 |
| [storefront/sql/runtime_grants.sql](../storefront/sql/runtime_grants.sql) | 21 | Grant 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20 · Select 21 |
| [storefront/sql/seed.sql](../storefront/sql/seed.sql) | 1 | Insert 1 |
| [storefront/sql/tasks.sql](../storefront/sql/tasks.sql) | 21 | Create 2, 164, 165 · Grant 6, 7, 8, 12, 166 · Transaction 14, 17, 168, 177 · VariableSet 15, 29, 31 · Insert 16, 30 · Do 18, 34, 81, 169 |
| [upstream/visibility/channels.sql](../upstream/visibility/channels.sql) | 2 | Insert 1, 4 |

## Upstream compatibility harness

These 17 statements run outside Admin. They deliberately use a separate PostgreSQL session or inspect the database independently of Admin's HTTP responses. They stay in the compatibility harness.

| Source | Lines | Purpose |
|---|---|---|
| [Cart lock](../upstream/cart/cart-lock.mjs) | 24, 25, 26, 33, 36, 47 | Begin, set the idle timeout, lock the cart, observe waiters, change the collection under a guard and commit |
| [Payments](../upstream/payments/payment-module.mjs) | 25, 34, 44, 60, 61 | Reverse payment, inspect sessions, confirm payment, start authorization and read capture state |
| [Regions](../upstream/regions/region-module.test.mjs) | 21 | Read the ordered country catalog for comparison |
| [Visibility](../upstream/visibility/visibility.mjs) | 31–35 | Begin, remove three kinds of test records and commit |
