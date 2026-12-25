extends RefCounted
## Formats public game events (docs/network-protocol.md §5.3) as short Russian log lines.
## Events are already public; hidden information (deck, hands, secret roles) is never shown.
## No class_name: use const EventFormatter = preload("res://scripts/ui/event_formatter.gd").

const UiTexts = preload("res://scripts/ui/ui_texts.gd")
const UiTheme = preload("res://scripts/ui/ui_theme.gd")


static func names_from_players(players: Array) -> Dictionary:
	var names: Dictionary = {}
	for entry in players:
		if typeof(entry) == TYPE_DICTIONARY:
			names[UiTexts.i(entry.get("player_id", -1), -1)] = UiTexts.s(entry.get("name", "?"), "?")
	return names


static func _name(names: Dictionary, player_id: int) -> String:
	return UiTexts.s(names.get(player_id, "Игрок %d" % player_id), "Игрок %d" % player_id)


static func _card_name(ref: Variant) -> String:
	if typeof(ref) == TYPE_DICTIONARY:
		var def_id := UiTexts.s(ref.get("def", ""))
		if def_id != "":
			return UiTexts.card_name_ru(def_id)
	return "карта"


static func plural(n: int, one: String, few: String, many: String) -> String:
	var mod10 := absi(n) % 10
	var mod100 := absi(n) % 100
	if mod10 == 1 and mod100 != 11:
		return one
	if mod10 >= 2 and mod10 <= 4 and (mod100 < 12 or mod100 > 14):
		return few
	return many


static func cards_phrase(n: int) -> String:
	return "%d %s" % [n, plural(n, "карту", "карты", "карт")]


# --- Event log entries -------------------------------------------------------

## Returns {text: String, color: Color}; text == "" when the event is not shown.
static func format(ev: Variant, names: Dictionary) -> Dictionary:
	if typeof(ev) != TYPE_DICTIONARY:
		return {"text": "", "color": UiTheme.CREAM_DIM}
	var e: Dictionary = ev
	var ev_type := UiTexts.s(e.get("type", ""))
	match ev_type:
		"game_started":
			var count := UiTexts.i(e.get("player_count", 0))
			return _line("Партия начата. Игроков: %d." % count, UiTheme.GOLD_LIGHT)
		"turn_started":
			return _line("Ход %d: %s" % [UiTexts.i(e.get("turn_number", 0)), _name(names, UiTexts.i(e.get("player_id", -1), -1))], UiTheme.GOLD_LIGHT)
		"phase_changed":
			return {"text": "", "color": UiTheme.MUTED}
		"recovered":
			return _line("%s восстанавливает стойкость (+%d)." % [_name(names, UiTexts.i(e.get("player_id", -1), -1)), UiTexts.i(e.get("amount", 0))], UiTheme.GREEN)
		"healed":
			return _line("%s восстанавливает стойкость (+%d)." % [_name(names, UiTexts.i(e.get("player_id", -1), -1)), UiTexts.i(e.get("amount", 0))], UiTheme.GREEN)
		"card_drawn":
			return _line("%s берёт %s." % [_name(names, UiTexts.i(e.get("player_id", -1), -1)), cards_phrase(UiTexts.i(e.get("count", 0)))], UiTheme.CREAM_DIM)
		"card_taken_from_discard":
			return _line("%s берёт из сброса: «%s»." % [_name(names, UiTexts.i(e.get("player_id", -1), -1)), _card_name(e.get("card", {}))], UiTheme.CREAM)
		"card_played":
			var actor := _name(names, UiTexts.i(e.get("player_id", -1), -1))
			var card_name := _card_name(e.get("card", {}))
			var target_id := UiTexts.i(e.get("target_id", -1), -1)
			if target_id >= 0:
				return _line("%s играет «%s» → %s." % [actor, card_name, _name(names, target_id)], UiTheme.CREAM)
			return _line("%s играет «%s»." % [actor, card_name], UiTheme.CREAM)
		"card_discarded":
			var reason := UiTexts.s(e.get("reason", ""))
			var who := _name(names, UiTexts.i(e.get("player_id", -1), -1))
			var discarded := _card_name(e.get("card", {}))
			# Parry discards are reported by the parry_played event instead.
			if reason == "parry" or reason == "weapon_parry":
				return {"text": "", "color": UiTheme.CREAM_DIM}
			match reason:
				"excess":
					return _line("%s сбрасывает лишнюю карту «%s»." % [who, discarded], UiTheme.MUTED)
				"geisha":
					return _line("%s сбрасывает «%s» (Гейша)." % [who, discarded], UiTheme.BLUE)
				"jujutsu":
					return _line("%s сбрасывает «%s» (Дзюдзюцу)." % [who, discarded], UiTheme.BLUE)
				"bushido":
					return _line("%s сбрасывает «%s» (Бусидо)." % [who, discarded], UiTheme.GOLD)
				"ability":
					return _line("%s сбрасывает «%s» (способность)." % [who, discarded], UiTheme.ORANGE)
			return _line("%s сбрасывает «%s»." % [who, discarded], UiTheme.CREAM_DIM)
		"parry_played":
			var parrier := _name(names, UiTexts.i(e.get("player_id", -1), -1))
			if UiTexts.b(e.get("weapon_parry", false)):
				return _line("%s парирует оружием: «%s»." % [parrier, _card_name(e.get("card", {}))], UiTheme.GOLD_LIGHT)
			return _line("%s парирует: «%s»." % [parrier, _card_name(e.get("card", {}))], UiTheme.GOLD_LIGHT)
		"attack_resolved":
			var attacker := _name(names, UiTexts.i(e.get("attacker_id", -1), -1))
			var victim := _name(names, UiTexts.i(e.get("target_id", -1), -1))
			if UiTexts.b(e.get("parried", false)):
				return _line("Атака %s на %s парирована." % [attacker, victim], UiTheme.CREAM_DIM)
			var text := "Атака %s на %s: ранение %d, потеря стойкости %d" % [attacker, victim, UiTexts.i(e.get("wounds", 0)), UiTexts.i(e.get("rp_lost", 0))]
			if UiTexts.b(e.get("defeated", false)):
				text += ", игрок побеждён!"
			return _line(text + ".", UiTheme.RED_BRIGHT)
		"wounds_dealt":
			var source := UiTexts.s(e.get("source_type", ""))
			if source == "weapon":
				# Weapon wounds are already described by attack_resolved.
				return {"text": "", "color": UiTheme.RED_BRIGHT}
			var source_name := "Боевой клич" if source == "battle_cry" else "Дзюдзюцу"
			return _line("%s получает ранение (%s): стойкость %d." % [_name(names, UiTexts.i(e.get("target_id", -1), -1)), source_name, UiTexts.i(e.get("rp_left", 0))], UiTheme.RED_BRIGHT)
		"player_defeated":
			return _line("%s побеждён! %s получает 1 честь." % [_name(names, UiTexts.i(e.get("player_id", -1), -1)), _name(names, UiTexts.i(e.get("by_player_id", -1), -1))], UiTheme.RED_BRIGHT)
		"honor_transferred":
			return _line("Честь: %s → %s (+%d)." % [_name(names, UiTexts.i(e.get("from_id", -1), -1)), _name(names, UiTexts.i(e.get("to_id", -1), -1)), UiTexts.i(e.get("amount", 0))], UiTheme.GOLD)
		"honor_lost":
			var reason_h := UiTexts.s(e.get("reason", ""))
			var why := "конец колоды" if reason_h == "deck_reshuffle" else "Бусидо"
			return _line("%s теряет %d %s (%s), осталось %d." % [_name(names, UiTexts.i(e.get("player_id", -1), -1)), UiTexts.i(e.get("amount", 1)), plural(UiTexts.i(e.get("amount", 1)), "очко чести", "очка чести", "очков чести"), why, UiTexts.i(e.get("honor_left", 0))], UiTheme.ORANGE)
		"resilience_discarded":
			return _line("%s сбрасывает стойкость (%d), осталось %d." % [_name(names, UiTexts.i(e.get("player_id", -1), -1)), UiTexts.i(e.get("amount", 1)), UiTexts.i(e.get("resilience_left", 0))], UiTheme.ORANGE)
		"diversion":
			return _line("%s берёт карту из руки %s." % [_name(names, UiTexts.i(e.get("player_id", -1), -1)), _name(names, UiTexts.i(e.get("target_id", -1), -1))], UiTheme.BLUE)
		"bushido_flipped":
			return _line("Бусидо: %s переворачивает «%s»." % [_name(names, UiTexts.i(e.get("player_id", -1), -1)), _card_name(e.get("card", {}))], UiTheme.GOLD)
		"bushido_passed":
			return _line("Бусидо переходит: %s → %s." % [_name(names, UiTexts.i(e.get("from_id", -1), -1)), _name(names, UiTexts.i(e.get("to_id", -1), -1))], UiTheme.GOLD)
		"bushido_discarded":
			return _line("%s сбрасывает Бусидо." % _name(names, UiTexts.i(e.get("player_id", -1), -1)), UiTheme.GOLD)
		"deck_reshuffled":
			return _line("Колода перемешана (карт: %d)." % UiTexts.i(e.get("deck_count", 0)), UiTheme.ORANGE)
		"turn_auto_passed":
			return _line("%s: нет доступных действий — ход передан дальше." % _name(names, UiTexts.i(e.get("player_id", -1), -1)), UiTheme.MUTED)
		"turn_ended":
			return {"text": "", "color": UiTheme.MUTED}
		"game_finished":
			return _line("Партия завершена: %s. Победитель — %s." % [UiTexts.reason_name(UiTexts.s(e.get("reason", ""))), UiTexts.team_name(UiTexts.s(e.get("winner_team", "")))], UiTheme.GOLD_LIGHT)
	return {"text": "", "color": UiTheme.CREAM_DIM}


static func _line(text: String, color: Color) -> Dictionary:
	return {"text": text, "color": color}
