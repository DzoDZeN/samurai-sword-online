extends RefCounted
## Shared string constants used by GameCore, the server, the protocol and the UI.
## All enums are plain String constants so that they serialize directly over RPC.

# --- Turn phases ---
const PHASE_RECOVER := "recover"
const PHASE_DRAW := "draw"
const PHASE_PLAY := "play"
const PHASE_DISCARD := "discard"

# --- Roles / teams ---
const ROLE_SHOGUN := "shogun"
const ROLE_SAMURAI := "samurai"
const ROLE_NINJA := "ninja"
const ROLE_RONIN := "ronin"

const TEAM_SHOGUN_SAMURAI := "shogun_samurai"
const TEAM_NINJA := "ninja"
const TEAM_RONIN := "ronin"

# --- Cards ---
const CARD_WEAPON := "weapon"
const CARD_ACTION := "action"
const CARD_PROPERTY := "property"

# --- Game status ---
const STATUS_IN_PROGRESS := "in_progress"
const STATUS_FINISHED := "finished"

# --- Pending decisions (who must respond right now) ---
const PENDING_PARRY := "parry"
const PENDING_BATTLE_CRY := "battle_cry"
const PENDING_JUJUTSU := "jujutsu"
const PENDING_BUSHIDO := "bushido"
const PENDING_IEYASU_DRAW := "ieyasu_draw"

# --- Action types accepted by GameEngine.apply_action ---
const ACTION_PLAY_CARD := "play_card"
const ACTION_USE_ABILITY := "use_ability"
const ACTION_END_TURN := "end_turn"
const ACTION_DISCARD_CARD := "discard_card"
const ACTION_RESPOND := "respond"

# --- Character abilities ---
const ABILITY_NOBUNAGA_DRAW := "nobunaga_draw"

# --- Decisions accepted in a "respond" action ---
const DECISION_PARRY := "parry"
const DECISION_WEAPON_PARRY := "weapon_parry"
const DECISION_DECLINE := "decline"
const DECISION_TAKE_WOUND := "take_wound"
const DECISION_DISCARD_WEAPON := "discard_weapon"
const DECISION_LOSE_HONOR := "lose_honor"
const DECISION_TAKE_DISCARD := "take_discard"
const DECISION_DRAW_DECK := "draw_deck"

# --- Game end reasons ---
const REASON_VICTORY_OF_HONOR := "victory_of_honor"
const REASON_VICTORY_OF_SWORDMASTER := "victory_of_swordmaster"

# --- Card effect identifiers (card_catalog.gd "effect" field) ---
const EFFECT_WEAPON := "weapon"
const EFFECT_PARRY := "parry"
const EFFECT_BATTLE_CRY := "battle_cry"
const EFFECT_BREATHING := "breathing"
const EFFECT_JUJUTSU := "jujutsu"
const EFFECT_TEA_CEREMONY := "tea_ceremony"
const EFFECT_DAIMYO := "daimyo"
const EFFECT_DIVERSION := "diversion"
const EFFECT_GEISHA := "geisha"
const EFFECT_BUSHIDO := "bushido"
const EFFECT_ARMOR := "armor"
const EFFECT_FOCUS := "focus"
const EFFECT_FAST_DRAW := "fast_draw"

# --- Character identifiers ---
const CHAR_BENKEI := "benkei"
const CHAR_CHIYOME := "chiyome"
const CHAR_GINCHIYO := "ginchiyo"
const CHAR_GOEMON := "goemon"
const CHAR_HANZO := "hanzo"
const CHAR_HIDEYOSHI := "hideyoshi"
const CHAR_IEYASU := "ieyasu"
const CHAR_KOJIRO := "kojiro"
const CHAR_MUSASHI := "musashi"
const CHAR_NOBUNAGA := "nobunaga"
const CHAR_TOMOE := "tomoe"
const CHAR_USHIWAKA := "ushiwaka"
