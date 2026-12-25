extends RefCounted
## Single source of truth for card / character / role data (see docs/game-rules.md §9).
## Changing numbers or copies here changes the game without touching rules, protocol or UI.
## Deck composition and some weapon stats are project assumptions [И] — see docs/game-rules.md §12.

const Enums = preload("res://scripts/shared/enums/game_enums.gd")

# --- Cards -------------------------------------------------------------------
# keys: name (English), name_ru, type (weapon|action|property), effect, copies,
#       difficulty (weapons only, 0 otherwise), damage (weapons only, 0 otherwise),
#       text_ru, text_en.
const CARDS := {
	# --- Weapons (32) ---
	"bo": {
		"name": "Bō", "name_ru": "Бо", "type": "weapon", "effect": "weapon",
		"copies": 6, "difficulty": 1, "damage": 1,
		"text_ru": "Атака оружием.",
		"text_en": "Weapon attack.",
	},
	"wakizashi": {
		"name": "Wakizashi", "name_ru": "Вакидзаси", "type": "weapon", "effect": "weapon",
		"copies": 5, "difficulty": 2, "damage": 1,
		"text_ru": "Атака оружием.",
		"text_en": "Weapon attack.",
	},
	"shuriken": {
		"name": "Shuriken", "name_ru": "Сюрикэн", "type": "weapon", "effect": "weapon",
		"copies": 6, "difficulty": 2, "damage": 1,
		"text_ru": "Атака оружием.",
		"text_en": "Weapon attack.",
	},
	"kusarigama": {
		"name": "Kusarigama", "name_ru": "Кусаригама", "type": "weapon", "effect": "weapon",
		"copies": 5, "difficulty": 2, "damage": 2,
		"text_ru": "Атака оружием.",
		"text_en": "Weapon attack.",
	},
	"naginata": {
		"name": "Naginata", "name_ru": "Нагината", "type": "weapon", "effect": "weapon",
		"copies": 4, "difficulty": 3, "damage": 2,
		"text_ru": "Атака оружием.",
		"text_en": "Weapon attack.",
	},
	"daikyu": {
		"name": "Daikyū", "name_ru": "Дайкю", "type": "weapon", "effect": "weapon",
		"copies": 3, "difficulty": 4, "damage": 2,
		"text_ru": "Атака оружием.",
		"text_en": "Weapon attack.",
	},
	"nodachi": {
		"name": "Nodachi", "name_ru": "Нодати", "type": "weapon", "effect": "weapon",
		"copies": 3, "difficulty": 3, "damage": 3,
		"text_ru": "Атака оружием.",
		"text_en": "Weapon attack.",
	},
	# --- Properties (15) ---
	"armor": {
		"name": "Armor", "name_ru": "Броня", "type": "property", "effect": "armor",
		"copies": 5, "difficulty": 0, "damage": 0,
		"text_ru": "Атаки по вам сложнее на 1.",
		"text_en": "Attacks against you are 1 harder.",
	},
	"focus": {
		"name": "Focus", "name_ru": "Сосредоточение", "type": "property", "effect": "focus",
		"copies": 4, "difficulty": 0, "damage": 0,
		"text_ru": "+1 атака оружием за ход.",
		"text_en": "+1 Weapon attack per turn.",
	},
	"fast_draw": {
		"name": "Fast Draw", "name_ru": "Быстрое выхватывание", "type": "property", "effect": "fast_draw",
		"copies": 4, "difficulty": 0, "damage": 0,
		"text_ru": "+1 ранение при попадании оружием.",
		"text_en": "+1 wound when a Weapon hits.",
	},
	"bushido": {
		"name": "Bushido", "name_ru": "Бусидо", "type": "property", "effect": "bushido",
		"copies": 2, "difficulty": 0, "damage": 0,
		"text_ru": "Перед любым игроком. В начале его хода верх колоды сбрасывается: Оружие — сбросьте Оружие из руки и передайте «Бусидо» влево или потеряйте 1 честь и сбросьте; иначе передайте влево. Только одно в игре.",
		"text_en": "Play in front of any player. At the start of their turn, flip the top deck card: Weapon — discard a Weapon and pass Bushido left, or lose 1 Honor and discard it; otherwise pass left. Only one in play.",
	},
	# --- Actions (43) ---
	"parry": {
		"name": "Parry", "name_ru": "Парирование", "type": "action", "effect": "parry",
		"copies": 16, "difficulty": 0, "damage": 0,
		"text_ru": "Ответ на атаку Оружием или «Боевой клич»: атака без эффекта. В свой ход не играется.",
		"text_en": "Response to a Weapon attack or Battle Cry: the attack has no effect. Cannot be played on your turn.",
	},
	"battle_cry": {
		"name": "Battle Cry", "name_ru": "Боевой клич", "type": "action", "effect": "battle_cry",
		"copies": 4, "difficulty": 0, "damage": 0,
		"text_ru": "Каждый другой не беззащитный (кроме Тиёмэ): «Парирование» (Хандзо — Оружием) или 1 ранение.",
		"text_en": "Each other non-harmless player (except Chiyome): Parry (Hanzō — a Weapon) or 1 wound.",
	},
	"breathing": {
		"name": "Breathing", "name_ru": "Дыхание", "type": "action", "effect": "breathing",
		"copies": 3, "difficulty": 0, "damage": 0,
		"text_ru": "Восстановить всю стойкость; выбранный другой игрок берёт 1 карту из колоды.",
		"text_en": "Recover all Resilience; the chosen other player draws 1 card.",
	},
	"jujutsu": {
		"name": "Jujutsu", "name_ru": "Дзюдзюцу", "type": "action", "effect": "jujutsu",
		"copies": 4, "difficulty": 0, "damage": 0,
		"text_ru": "Каждый другой не беззащитный (кроме Тиёмэ): сбросить Оружие или 1 ранение.",
		"text_en": "Each other non-harmless player (except Chiyome): discard a Weapon or take 1 wound.",
	},
	"tea_ceremony": {
		"name": "Tea Ceremony", "name_ru": "Чайная церемония", "type": "action", "effect": "tea_ceremony",
		"copies": 4, "difficulty": 0, "damage": 0,
		"text_ru": "Вы берёте 3 карты, остальные — по 1.",
		"text_en": "Draw 3 cards; each other player draws 1.",
	},
	"daimyo": {
		"name": "Daimyo", "name_ru": "Даймё", "type": "action", "effect": "daimyo",
		"copies": 4, "difficulty": 0, "damage": 0,
		"text_ru": "Взять 2 карты. Оставленная в руке до конца партии даёт +1 честь (не удваивается; у Ронина 0).",
		"text_en": "Draw 2 cards. If kept in hand at the end of the game: +1 Honor (not doubled; 0 for the Ronin).",
	},
	"diversion": {
		"name": "Diversion", "name_ru": "Отвлечение", "type": "action", "effect": "diversion",
		"copies": 4, "difficulty": 0, "damage": 0,
		"text_ru": "Взять 1 случайную карту из руки другого игрока.",
		"text_en": "Take 1 random card from another player's hand.",
	},
	"geisha": {
		"name": "Geisha", "name_ru": "Гейша", "type": "action", "effect": "geisha",
		"copies": 4, "difficulty": 0, "damage": 0,
		"text_ru": "Цель сбрасывает свойство перед собой (на ваш выбор, включая «Бусидо») или случайную карту из руки.",
		"text_en": "Target discards a Property in front of them (your choice, including Bushido) or a random card from hand.",
	},
}

# Deterministic order used when building the initial deck.
const CARD_ORDER := [
	"bo", "wakizashi", "shuriken", "kusarigama", "naginata", "daikyu", "nodachi",
	"armor", "focus", "fast_draw", "bushido",
	"parry", "battle_cry", "breathing", "jujutsu", "tea_ceremony", "daimyo", "diversion", "geisha",
]

const TOTAL_DECK_SIZE := 90

# --- Characters (12) ---------------------------------------------------------
const CHARACTER_IDS := [
	"benkei", "chiyome", "ginchiyo", "goemon", "hanzo", "hideyoshi",
	"ieyasu", "kojiro", "musashi", "nobunaga", "tomoe", "ushiwaka",
]

const CHARACTERS := {
	"benkei": {
		"name": "Benkei", "name_ru": "Бэнкэй", "resilience": 5,
		"text_ru": "Все атакуют вас со сложностью +1.",
		"text_en": "All attacks against you have difficulty +1.",
	},
	"chiyome": {
		"name": "Chiyome", "name_ru": "Тиёмэ", "resilience": 4,
		"text_ru": "Ранения только от Оружия; «Боевой клич» и «Дзюдзюцу» не действуют.",
		"text_en": "Only Weapon cards wound you; Battle Cry and Jujutsu do not affect you.",
	},
	"ginchiyo": {
		"name": "Ginchiyo", "name_ru": "Гинтиё", "resilience": 4,
		"text_ru": "Атака Оружием наносит на 1 ранение меньше (минимум 1).",
		"text_en": "Weapon attacks deal 1 less wound (minimum 1).",
	},
	"goemon": {
		"name": "Goemon", "name_ru": "Гоэмон", "resilience": 5,
		"text_ru": "+1 атака Оружием за ход.",
		"text_en": "+1 Weapon attack per turn.",
	},
	"hanzo": {
		"name": "Hanzō", "name_ru": "Хандзо", "resilience": 4,
		"text_ru": "Оружие из руки можно сыграть как «Парирование», если в руке есть ещё карта. Работает и против «Боевого клича».",
		"text_en": "Play a Weapon from hand as a Parry if you hold another card. Also works against Battle Cry.",
	},
	"hideyoshi": {
		"name": "Hideyoshi", "name_ru": "Хидэёси", "resilience": 4,
		"text_ru": "+1 карта в фазе добора.",
		"text_en": "+1 card in the Draw phase.",
	},
	"ieyasu": {
		"name": "Ieyasu", "name_ru": "Иэясу", "resilience": 5,
		"text_ru": "В фазе добора можно взять верх сброса как первую карту, остальные — из колоды.",
		"text_en": "In the Draw phase take the top discard as your first draw; the rest come from the deck.",
	},
	"kojiro": {
		"name": "Kojirō", "name_ru": "Кодзиро", "resilience": 5,
		"text_ru": "Ваше Оружие поражает цель с любой сложностью.",
		"text_en": "Your Weapons hit at any difficulty.",
	},
	"musashi": {
		"name": "Musashi", "name_ru": "Мусаси", "resilience": 5,
		"text_ru": "Атаки Оружием наносят +1 ранение.",
		"text_en": "Your Weapon attacks deal +1 wound.",
	},
	"nobunaga": {
		"name": "Nobunaga", "name_ru": "Нобунага", "resilience": 5,
		"text_ru": "В фазе игры сбросьте 1 стойкость (не последнюю), чтобы взять карту.",
		"text_en": "In the Play phase discard 1 Resilience (not the last) to draw a card.",
	},
	"tomoe": {
		"name": "Tomoe", "name_ru": "Томоэ", "resilience": 5,
		"text_ru": "После успешной атаки Оружием берите 1 карту (даже если ранено больше).",
		"text_en": "After a successful Weapon attack, draw 1 card (even if more than 1 wound).",
	},
	"ushiwaka": {
		"name": "Ushiwaka", "name_ru": "Усивака", "resilience": 4,
		"text_ru": "За каждое ранение от Оружия берите 1 карту.",
		"text_en": "Draw 1 card per wound taken from a Weapon.",
	},
}

# --- Roles / setup -----------------------------------------------------------
const ROLES := {
	"shogun": {"name": "Shogun", "name_ru": "Сёгун", "team": "shogun_samurai"},
	"samurai": {"name": "Samurai", "name_ru": "Самурай", "team": "shogun_samurai"},
	"ninja": {"name": "Ninja", "name_ru": "Ниндзя", "team": "ninja"},
	"ronin": {"name": "Ronin", "name_ru": "Ронин", "team": "ronin"},
}

const TEAMS := {
	"shogun_samurai": {"name": "Shogun & Samurai", "name_ru": "Сёгун и Самураи"},
	"ninja": {"name": "Ninja", "name_ru": "Ниндзя"},
	"ronin": {"name": "Ronin", "name_ru": "Ронин"},
}

## Fixed order of teams in Result.teams.
const TEAM_ORDER := ["shogun_samurai", "ninja", "ronin"]

const ROLE_SETS := {
	1: {"shogun": 1, "samurai": 0, "ninja": 0, "ronin": 0},
	2: {"shogun": 1, "samurai": 0, "ninja": 1, "ronin": 0},
	3: {"shogun": 1, "samurai": 0, "ninja": 2, "ronin": 0},
	4: {"shogun": 1, "samurai": 1, "ninja": 2, "ronin": 0},
	5: {"shogun": 1, "samurai": 1, "ninja": 2, "ronin": 1},
	6: {"shogun": 1, "samurai": 1, "ninja": 3, "ronin": 1},
	7: {"shogun": 1, "samurai": 2, "ninja": 3, "ronin": 1},
}

## Starting Honor by player count: {"shogun": int, "other": int}.
## 1 and 2 are admin test-match interpretations [И] (docs/game-rules.md §2.1).
const HONOR_SETUP := {
	1: {"shogun": 6, "other": 3},
	2: {"shogun": 5, "other": 3},
	3: {"shogun": 6, "other": 3},
	4: {"shogun": 5, "other": 3},
	5: {"shogun": 5, "other": 3},
	6: {"shogun": 5, "other": 4},
	7: {"shogun": 5, "other": 4},
}

## Starting hand size by clockwise offset from the Shogun (0 = Shogun).
const HAND_SIZES := [4, 5, 5, 6, 6, 7, 7]

const NINJA_STARS := [1, 2, 3]


static func get_card(def_id: String) -> Dictionary:
	return CARDS.get(def_id, {})


static func get_character(char_id: String) -> Dictionary:
	return CHARACTERS.get(char_id, {})


static func get_role(role: String) -> Dictionary:
	return ROLES.get(role, {})


static func team_of_role(role: String) -> String:
	return str(ROLES.get(role, {}).get("team", ""))


static func initial_hand_size(player_count: int, clockwise_offset: int) -> int:
	if clockwise_offset < 0 or clockwise_offset >= player_count or clockwise_offset >= HAND_SIZES.size():
		return 0
	return int(HAND_SIZES[clockwise_offset])


static func starting_honor(player_count: int, is_shogun: bool) -> int:
	var setup: Dictionary = HONOR_SETUP.get(player_count, HONOR_SETUP[4])
	return int(setup["shogun"] if is_shogun else setup["other"])


## Role multiplier (see docs/game-rules.md §10.1).
## For ninja in a 4-player game, pass top_ninja_stars = the highest ninja star value in the game.
static func multiplier(role: String, player_count: int, ninja_stars: int = 0, top_ninja_stars: int = 0) -> int:
	match role:
		Enums.ROLE_SHOGUN:
			return 2 if player_count == 3 else 1
		Enums.ROLE_SAMURAI:
			return 2 if player_count == 4 or player_count == 6 else 1
		Enums.ROLE_NINJA:
			if player_count == 4 and ninja_stars > 0 and ninja_stars >= top_ninja_stars:
				return 2
			return 1
		Enums.ROLE_RONIN:
			if player_count == 5:
				return 2
			if player_count == 6 or player_count == 7:
				return 3
			return 0
	return 0


## Builds the shuffled 90-card deck as Array of {"uid": int, "def": String}.
## The top of the deck is the LAST element of the returned array.
static func build_initial_deck(rng: RandomNumberGenerator) -> Array:
	var deck_cards: Array = []
	var uid := 0
	for def_id in CARD_ORDER:
		var def: Dictionary = CARDS[def_id]
		var copies: int = int(def["copies"])
		for i in copies:
			uid += 1
			deck_cards.append({"uid": uid, "def": def_id})
	shuffle_array(deck_cards, rng)
	return deck_cards


## Deterministic Fisher-Yates shuffle using the supplied RNG only.
static func shuffle_array(arr: Array, rng: RandomNumberGenerator) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		if i != j:
			var tmp: Variant = arr[i]
			arr[i] = arr[j]
			arr[j] = tmp
