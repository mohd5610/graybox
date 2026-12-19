extends RefCounted
## War mode content: weapons, categories and units.
##
## Everything the simulation needs about a soldier lives here. Adding a new
## unit is one entry in UNITS plus its key in a category's `units` list; the
## cards, spawning, AI and combat all read from these tables.

# ------------------------------------------------------------------ weapons
# damage      per projectile (a shotgun fires `pellets` of them)
# rpm         rounds per minute -> seconds between shots
# range       maximum distance the AI will open fire at (metres)
# speed       projectile speed (m/s), bullets are real objects with travel time
# spread      cone half-angle in degrees at rest
# move_spread extra cone half-angle added while walking
# range_spread extra cone half-angle in degrees at maximum range, so distant
#              fire is loose while close fire stays accurate
# pellets     projectiles per trigger pull
const WEAPONS = {
	"ak47": {
		"name": "AK-47",
		"damage": 16.0,
		"rpm": 480.0,
		"range": 34.0,
		"speed": 165.0,
		"spread": 0.95,
		"move_spread": 2.1,
		"range_spread": 3.2,
		"pellets": 1,
		"tracer": Color(1.0, 0.78, 0.36, 0.85),
		"muzzle": 0.62, "mag": 30, "reload": 1.7,
		"report": 0.9,
	},
	"shotgun": {
		"name": "Shotgun",
		"damage": 8.0,
		"rpm": 72.0,
		"range": 13.5,
		"speed": 120.0,
		"spread": 4.6,
		"move_spread": 2.4,
		"range_spread": 2.0,
		"pellets": 8,
		"tracer": Color(1.0, 0.62, 0.28, 0.8),
		"muzzle": 0.5, "mag": 6, "reload": 2.4,
		"report": 1.15,
	},
}

# ------------------------------------------------------------------ categories
# Locked categories are shown greyed out with a padlock, exactly like the
# reference layout. `units` lists the unit keys that live in the category.
const CATEGORIES = [
	{"key": 1, "id": "infantry", "name": "Infantry", "icon": "rifle", "units": ["ak47_soldier", "shotgun_soldier"], "locked": false},
	{"key": 2, "id": "specials", "name": "Specials", "icon": "star", "units": [], "locked": true},
	{"key": 3, "id": "antivehicle", "name": "Anti Vehicle", "icon": "rocket", "units": [], "locked": true},
	{"key": 4, "id": "vehicles", "name": "Vehicles", "icon": "tank", "units": [], "locked": true},
	{"key": 5, "id": "helicopters", "name": "Helicopters", "icon": "heli", "units": [], "locked": true},
	{"key": 6, "id": "planes", "name": "Planes", "icon": "plane", "units": [], "locked": true},
	{"key": 7, "id": "ships", "name": "Ships", "icon": "ship", "units": [], "locked": true},
]

# ------------------------------------------------------------------ units
# hp       health pool
# speed    walk speed (m/s)
# weapon   key into WEAPONS
# radius   collision / hit radius for projectiles
const UNITS = {
	"ak47_soldier": {
		"name": "AK-47 Soldier",
		"short": "AK-47",
		"category": "infantry",
		"weapon": "ak47",
		"hp": 100.0,
		"speed": 2.75,
		"radius": 0.32,
		"desc": "Medium rate of fire, medium range",
	},
	"shotgun_soldier": {
		"name": "Shotgun Soldier",
		"short": "Shotgun",
		"category": "infantry",
		"weapon": "shotgun",
		"hp": 115.0,
		"speed": 2.95,
		"radius": 0.32,
		"desc": "Eight pellets, lethal up close",
	},
}

static func weapon(unit_key: String) -> Dictionary:
	var u: Dictionary = UNITS.get(unit_key, {})
	return WEAPONS.get(u.get("weapon", "ak47"), WEAPONS["ak47"])

static func category_by_id(id: String) -> Dictionary:
	for c in CATEGORIES:
		if c.id == id:
			return c
	return {}

static func category_by_key(key: int) -> Dictionary:
	for c in CATEGORIES:
		if int(c.key) == key:
			return c
	return {}

static func units_in(id: String) -> Array:
	var out: Array = []
	for ukey in UNITS:
		if UNITS[ukey].category == id:
			out.append(ukey)
	return out
