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
		"text_ru": "Атака: сложность 1, 1 ранение.",
		"text_en": "Attack: difficulty 1, 1 wound.",
	},
	"wakizashi": {
		"name": "Wakizashi", "name_ru": "Вакидзаси", "type": "weapon", "effect": "weapon",
		"copies": 5, "difficulty": 2, "damage": 1,
		"text_ru": "Атака: сложность 2, 1 ранение.",
		"text_en": "Attack: difficulty 2, 1 wound.",
	},
	"shuriken": {
		"name": "Shuriken", "name_ru": "Сюрикэн", "type": "weapon", "effect": "weapon",
		"copies": 6, "difficulty": 2, "damage": 1,
		"text_ru": "Атака: сложность 2, 1 ранение.",
		"text_en": "Attack: difficulty 2, 1 wound.",
	},
	"kusarigama": {
		"name": "Kusarigama", "name_ru": "Кусаригама", "type": "weapon", "effect": "weapon",
		"copies": 5, "difficulty": 2, "damage": 2,
		"text_ru": "Атака: сложность 2, 2 ранения.",
		"text_en": "Attack: difficulty 2, 2 wounds.",
	},
	"naginata": {
		"name": "Naginata", "name_ru": "Нагината", "type": "weapon", "effect": "weapon",
		"copies": 4, "difficulty": 3, "damage": 2,
		"text_ru": "Атака: сложность 3, 2 ранения.",
		"text_en": "Attack: difficulty 3, 2 wounds.",
	},
	"daikyu": {
		"name": "Daikyū", "name_ru": "Дайкю", "type": "weapon", "effect": "weapon",
		"copies": 3, "difficulty": 4, "damage": 2,
		"text_ru": "Атака: сложность 4, 2 ранения.",
		"text_en": "Attack: difficulty 4, 2 wounds.",
	},
	"nodachi": {
		"name": "Nodachi", "name_ru": "Нодати", "type": "weapon", "effect": "weapon",
		"copies": 3, "difficulty": 3, "damage": 3,
		"text_ru": "Атака: сложность 3, 3 ранения.",
		"text_en": "Attack: difficulty 3, 3 wounds.",
	},
	# --- Properties (15) ---
	"armor": {
		"name": "Armor", "name_ru": "Броня", "type": "property", "effect": "armor",
		"copies": 5, "difficulty": 0, "damage": 0,
		"text_ru": "Каждая «Броня» перед вами повышает сложность атак на вас на 1.",
		"text_en": "Each Armor in front of you increases the difficulty of attacks against you by 1.",
	},
	"focus": {
		"name": "Focus", "name_ru": "Сосредоточение", "type": "property", "effect": "focus",
		"copies": 4, "difficulty": 0, "damage": 0,
		"text_ru": "Вы можете сыграть на 1 карту Оружия в ход больше за каждое «Сосредоточение».",
		"text_en": "You may play 1 additional Weapon card per turn for each Focus.",
	},
	"fast_draw": {
		"name": "Fast Draw", "name_ru": "Быстрое выхватывание", "type": "property", "effect": "fast_draw",
		"copies": 4, "difficulty": 0, "damage": 0,
		"text_ru": "Каждое «Быстрое выхватывание» перед вами: +1 ранение при попадании Оружием.",
		"text_en": "Each Fast Draw in front of you: +1 wound when a Weapon hits.",
	},
	"bushido": {
		"name": "Bushido", "name_ru": "Бусидо", "type": "property", "effect": "bushido",
		"copies": 2, "difficulty": 0, "damage": 0,
		"text_ru": "Кладётся перед любым игроком. В начале его хода верхняя карта колоды сбрасывается: если это Оружие — сбросьте Оружие из руки и передайте «Бусидо» игроку слева или потеряйте 1 честь и сбросьте «Бусидо»; иначе «Бусидо» передаётся игроку слева. В игре может быть только одно «Бусидо».",
		"text_en": "Play in front of any player. At the start of their turn, flip and discard the top deck card: if it is a Weapon, discard a Weapon from hand and pass Bushido left, or lose 1 Honor and discard Bushido; otherwise pass Bushido left. Only one Bushido can be in play.",
	},
	# --- Actions (43) ---
	"parry": {
		"name": "Parry", "name_ru": "Парирование", "type": "action", "effect": "parry",
		"copies": 16, "difficulty": 0, "damage": 0,
		"text_ru": "Ответ на атаку Оружием, нацеленную на вас, или на «Боевой клич»: атака не имеет эффекта. Нельзя играть в свой ход.",
		"text_en": "Play in response to a Weapon attack against you or a Battle Cry: the attack has no effect. Cannot be played actively.",
	},
	"battle_cry": {
		"name": "Battle Cry", "name_ru": "Боевой клич", "type": "action", "effect": "battle_cry",
		"copies": 4, "difficulty": 0, "damage": 0,
		"text_ru": "Каждый не беззащитный другой игрок (кроме Тиёмэ) выбирает: сыграть «Парирование» (Хандзо может Оружием) или получить 1 ранение.",
		"text_en": "Each non-harmless other player (except Chiyome) chooses: play Parry (or Hanzō a Weapon) or take 1 wound.",
	},
	"breathing": {
		"name": "Breathing", "name_ru": "Дыхание", "type": "action", "effect": "breathing",
		"copies": 3, "difficulty": 0, "damage": 0,
		"text_ru": "Вы восстанавливаете всю стойкость. Затем выбранный другой игрок берёт 1 карту из колоды.",
		"text_en": "Recover all Resilience. Then choose another player who draws 1 card.",
	},
	"jujutsu": {
		"name": "Jujutsu", "name_ru": "Дзюдзюцу", "type": "action", "effect": "jujutsu",
		"copies": 4, "difficulty": 0, "damage": 0,
		"text_ru": "Каждый не беззащитный другой игрок (кроме Тиёмэ) выбирает: сбросить Оружие из руки или получить 1 ранение.",
		"text_en": "Each non-harmless other player (except Chiyome) chooses: discard a Weapon from hand or take 1 wound.",
	},
	"tea_ceremony": {
		"name": "Tea Ceremony", "name_ru": "Чайная церемония", "type": "action", "effect": "tea_ceremony",
		"copies": 4, "difficulty": 0, "damage": 0,
		"text_ru": "Вы берёте 3 карты из колоды; каждый другой игрок берёт 1 карту.",
		"text_en": "Draw 3 cards; each other player draws 1 card.",
	},
	"daimyo": {
		"name": "Daimyo", "name_ru": "Даймё", "type": "action", "effect": "daimyo",
		"copies": 4, "difficulty": 0, "damage": 0,
		"text_ru": "Сыграть: возьмите 2 карты. Если оставите «Даймё» в руке до конца партии — +1 честь (не удваивается; у Ронина 0).",
		"text_en": "Play: draw 2 cards. If kept in hand at the end of the game: +1 Honor (not doubled; 0 for the Ronin).",
	},
	"diversion": {
		"name": "Diversion", "name_ru": "Отвлечение", "type": "action", "effect": "diversion",
		"copies": 4, "difficulty": 0, "damage": 0,
		"text_ru": "Возьмите 1 случайную карту из руки любого другого игрока и добавьте в свою руку.",
		"text_en": "Take 1 random card from any other player's hand and add it to yours.",
	},
	"geisha": {
		"name": "Geisha", "name_ru": "Гейша", "type": "action", "effect": "geisha",
		"copies": 4, "difficulty": 0, "damage": 0,
		"text_ru": "Выбранный игрок сбрасывает 1 карту Свойства перед собой (на ваш выбор, включая «Бусидо») или случайную карту из руки.",
		"text_en": "Choose a player: they discard a Property in front of them (your choice, including Bushido) or a random card from hand.",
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
		"text_ru": "Все остальные игроки атакуют вас со сложностью +1.",
		"text_en": "All other players attack you with difficulty +1.",
	},
	"chiyome": {
		"name": "Chiyome", "name_ru": "Тиёмэ", "resilience": 4,
		"text_ru": "Вы получаете ранения только от карт Оружия. «Боевой клич» и «Дзюдзюцу» на вас не действуют (вы не участвуете в их розыгрыше).",
		"text_en": "You only take wounds from Weapon cards. Battle Cry and Jujutsu do not affect you.",
	},
	"ginchiyo": {
		"name": "Ginchiyo", "name_ru": "Гинтиё", "resilience": 4,
		"text_ru": "Атака Оружием наносит вам на 1 ранение меньше (минимум 1).",
		"text_en": "Weapon attacks deal 1 less wound to you (minimum 1).",
	},
	"goemon": {
		"name": "Goemon", "name_ru": "Гоэмон", "resilience": 5,
		"text_ru": "Вы можете сыграть 1 дополнительную карту Оружия за ход.",
		"text_en": "You may play 1 additional Weapon card per turn.",
	},
	"hanzo": {
		"name": "Hanzō", "name_ru": "Хандзо", "resilience": 4,
		"text_ru": "Вы можете сыграть карту Оружия из руки как Парирование, если в руке есть хотя бы ещё одна карта. Работает и в ответ на Боевой клич.",
		"text_en": "You may play a Weapon card from hand as a Parry if it is not the only card in your hand. Also works against Battle Cry.",
	},
	"hideyoshi": {
		"name": "Hideyoshi", "name_ru": "Хидэёси", "resilience": 4,
		"text_ru": "В фазе добора вы берёте на 1 карту больше.",
		"text_en": "You draw 1 additional card in the Draw phase.",
	},
	"ieyasu": {
		"name": "Ieyasu", "name_ru": "Иэясу", "resilience": 5,
		"text_ru": "В фазе добора вы можете взять верхнюю карту сброса как первую карту добора; остальные карты добра берутся из колоды.",
		"text_en": "In the Draw phase you may take the top discard card as your first draw; the rest are drawn from the deck.",
	},
	"kojiro": {
		"name": "Kojirō", "name_ru": "Кодзиро", "resilience": 5,
		"text_ru": "Ваше Оружие может поразить цель с любой сложностью, независимо от значения на карте Оружия.",
		"text_en": "Your Weapons can hit a target at any difficulty, regardless of the Weapon's value.",
	},
	"musashi": {
		"name": "Musashi", "name_ru": "Мусаси", "resilience": 5,
		"text_ru": "Ваши атаки Оружием наносят 1 дополнительное ранение (не относится к не-оружию).",
		"text_en": "Your Weapon attacks deal 1 additional wound.",
	},
	"nobunaga": {
		"name": "Nobunaga", "name_ru": "Нобунага", "resilience": 5,
		"text_ru": "В фазе игры вы можете сбросить 1 пункт стойкости (кроме последнего), чтобы взять 1 карту из колоды.",
		"text_en": "In the Play phase you may discard 1 Resilience (not the last one) to draw 1 card.",
	},
	"tomoe": {
		"name": "Tomoe", "name_ru": "Томоэ", "resilience": 5,
		"text_ru": "Каждый раз, когда вы успешно атакуете Оружием, вы берёте 1 карту из колоды (только 1, даже если ранено больше).",
		"text_en": "Whenever you successfully attack with a Weapon, draw 1 card.",
	},
	"ushiwaka": {
		"name": "Ushiwaka", "name_ru": "Усивака", "resilience": 4,
		"text_ru": "Каждый раз, когда вы получаете ранения от карты Оружия, вы берёте 1 карту за каждое ранение.",
		"text_en": "Whenever you take wounds from a Weapon card, draw 1 card per wound.",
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
	3: {"shogun": 1, "samurai": 0, "ninja": 2, "ronin": 0},
	4: {"shogun": 1, "samurai": 1, "ninja": 2, "ronin": 0},
	5: {"shogun": 1, "samurai": 1, "ninja": 2, "ronin": 1},
	6: {"shogun": 1, "samurai": 1, "ninja": 3, "ronin": 1},
	7: {"shogun": 1, "samurai": 2, "ninja": 3, "ronin": 1},
}

## Starting Honor by player count: {"shogun": int, "other": int}.
const HONOR_SETUP := {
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
