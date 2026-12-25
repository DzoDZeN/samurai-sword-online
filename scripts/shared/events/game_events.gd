extends RefCounted
## Public game event type constants (see docs/network-protocol.md §5.3).
## Events are plain Dictionaries: { "type": <one of these>, ...fields }.
## They never contain hidden information (deck order, card identities in hands).

const GAME_STARTED := "game_started"
const TURN_STARTED := "turn_started"
const PHASE_CHANGED := "phase_changed"
const RECOVERED := "recovered"
const CARD_DRAWN := "card_drawn"
const CARD_TAKEN_FROM_DISCARD := "card_taken_from_discard"
const CARD_PLAYED := "card_played"
const CARD_DISCARDED := "card_discarded"
const PARRY_PLAYED := "parry_played"
const ATTACK_RESOLVED := "attack_resolved"
const WOUNDS_DEALT := "wounds_dealt"
const PLAYER_DEFEATED := "player_defeated"
const HONOR_TRANSFERRED := "honor_transferred"
const HONOR_LOST := "honor_lost"
const RESILIENCE_DISCARDED := "resilience_discarded"
const HEALED := "healed"
const DIVERSION := "diversion"
const BUSHIDO_FLIPPED := "bushido_flipped"
const BUSHIDO_PASSED := "bushido_passed"
const BUSHIDO_DISCARDED := "bushido_discarded"
const DECK_RESHUFFLED := "deck_reshuffled"
const TURN_AUTO_PASSED := "turn_auto_passed"
const TURN_ENDED := "turn_ended"
const GAME_FINISHED := "game_finished"

# Card discard reasons (CARD_DISCARDED.reason)
const DISCARD_EXCESS := "excess"
const DISCARD_GEISHA := "geisha"
const DISCARD_JUJUTSU := "jujutsu"
const DISCARD_WEAPON_PARRY := "weapon_parry"
const DISCARD_PARRY := "parry"
const DISCARD_BUSHIDO := "bushido"
const DISCARD_ABILITY := "ability"

# Wound sources (WOUNDS_DEALT.source_type)
const SOURCE_WEAPON := "weapon"
const SOURCE_BATTLE_CRY := "battle_cry"
const SOURCE_JUJUTSU := "jujutsu"

# Honor loss reasons (HONOR_LOST.reason)
const HONOR_REASON_DECK := "deck_reshuffle"
const HONOR_REASON_BUSHIDO := "bushido"

# Honor transfer reasons (HONOR_TRANSFERRED.reason)
const HONOR_TRANSFER_DEFEAT := "defeat"

## Builds a public card reference: { "uid": int, "def": String }.
static func card_ref(uid: int, def_id: String) -> Dictionary:
	return {"uid": uid, "def": def_id}
