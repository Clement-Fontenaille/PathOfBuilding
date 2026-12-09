-- Benchmark of the default effects of non-damaging ailments (see TEST.md at the root of the branch).
-- For each build, against a Pinnacle boss, with every ailment checked in the configuration, it measures:
-- - the predicted ailments, and whether they settled;
-- - the node power map (Full DPS, nodes at most 5 points away) and the uniques list (each unique in its first valid
--   slot), once with the predicted values typed in (no prediction, PoB's usual cost) and once left empty (predicted).
-- Costs are counted, not timed: calls to calcs.perform, per comparison and in total, and evaluations made by the solver.
-- The predicted values are also recorded against an Uber boss.
-- BENCH_BUILD selects one build file of bench/builds (all of them by default). Results go to a JSON file per build,
-- read by bench/report.py, and a line per build to stdout.

local calcs = require("Modules.CalcBase")
local mainObject = __mainObject__.main

local builds = {
	["01"] = "Tendrillito - Elementalist",
	["02"] = "Naelektryzowany_Dziadek - Inquisitor",
	["03"] = "NursulTanos - Elementalist",
	["04"] = "黑影女巫丶毅 - Elementalist",
	["05"] = "szklt - Elementalist",
	["06"] = "恭喜發財入冬快樂 - Elementalist",
	["07"] = "Mogg_ - Luminary",
	["08"] = "Landriya - Deadeye",
	["09"] = "Silent_Covens - Deadeye",
	["10"] = "Hansa_Umbra - Deadeye",
	["11"] = "IlmoraVII - Deadeye",
	["12"] = "Reliquarian",
	["13"] = "Warunos - Assassin",
	["14"] = "맞으면하앙 - Assassin",
	["15"] = "XibalbaRavenous - Elementalist",
	["16"] = "CrackelingCovenCraven - Elementalist",
}

-- The job log gets a line per build; the run summary only shows the consolidated report
local function report(line)
	print(line)
end

-- Minimal JSON encoder for the result files
local function toJSON(value)
	local t = type(value)
	if t == "table" then
		if value[1] ~= nil or next(value) == nil then
			local parts = { }
			for _, v in ipairs(value) do table.insert(parts, toJSON(v)) end
			return "[" .. table.concat(parts, ",") .. "]"
		end
		local keys = { }
		for k in pairs(value) do table.insert(keys, k) end
		table.sort(keys)
		local parts = { }
		for _, k in ipairs(keys) do table.insert(parts, toJSON(tostring(k)) .. ":" .. toJSON(value[k])) end
		return "{" .. table.concat(parts, ",") .. "}"
	elseif t == "string" then
		local escaped = value:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("%c", function(c) return string.format("\\u%04x", c:byte()) end)
		return '"' .. escaped .. '"'
	elseif t == "number" then
		return value ~= value and "null" or string.format("%.6g", value)
	elseif t == "boolean" then
		return tostring(value)
	end
	return "null"
end
local benchDir = os.getenv("BENCH_DIR") or "../bench"
local resultDir = os.getenv("BENCH_RESULTS") or "../bench-results"

-- Counters
local performs, solverEvaluations, solves, unsettled = 0, 0, 0, 0
local perform = calcs.perform
calcs.perform = function(...)
	performs = performs + 1
	return perform(...)
end
local solve = calcs.solveAilmentDefaults
calcs.solveAilmentDefaults = function(...)
	local before = performs
	local values, last, settled = solve(...)
	if values then
		solves = solves + 1
		solverEvaluations = solverEvaluations + (performs - before)
		if settled == false then
			unsettled = unsettled + 1
		end
	end
	return values, last, settled
end
local function resetCounters()
	performs, solverEvaluations, solves, unsettled = 0, 0, 0, 0
	if _G.AILMENT_TRACE then
		_G.AILMENT_TRACE.reset()
	end
end

local function rebuild()
	build.configTab:BuildModList()
	build.buildFlag = true
	runCallback("OnFrame")
end

-- Cost of each comparison: calls to calcs.perform per call of the comparison calculator, as a histogram and the
-- costliest comparisons
local function newCallStats()
	return { calls = 0, histogram = { }, costliest = { } }
end
local function countCall(stats, label, cost)
	stats.calls = stats.calls + 1
	local key = tostring(cost)
	stats.histogram[key] = (stats.histogram[key] or 0) + 1
	table.insert(stats.costliest, { label = label, cost = cost })
	table.sort(stats.costliest, function(a, b) return a.cost > b.cost end)
	if #stats.costliest > 20 then
		table.remove(stats.costliest)
	end
end
local function wrapCalcFunc(calcFunc, stats, labelOf)
	return function(override, ...)
		local before = performs
		local a, b = calcFunc(override, ...)
		countCall(stats, labelOf(override), performs - before)
		return a, b
	end
end

local function nodeLabel(override)
	local nodes = override and (override.addNodes or override.removeNodes)
	if not nodes then
		return "?"
	end
	local names = { }
	for node in pairs(nodes) do
		table.insert(names, node.dn or node.name or tostring(node.id))
		if #names >= 3 then
			break
		end
	end
	return (override.removeNodes and "remove " or "") .. table.concat(names, ", ")
end

local function measureNodePower()
	local fullDPSStat
	for _, stat in ipairs(data.powerStatList) do
		if stat.stat == "FullDPS" then
			fullDPSStat = stat
		end
	end
	local tab = build.calcsTab
	tab.powerStat = fullDPSStat
	tab.nodePowerMaxDepth = 5
	tab.powerMax = nil
	local stats = newCallStats()
	local calcFunc = tab.miscCalculator[1]
	tab.miscCalculator[1] = wrapCalcFunc(calcFunc, stats, nodeLabel)
	resetCounters()
	local started = os.clock()
	tab:PowerBuilder()
	stats.seconds = os.clock() - started
	tab.miscCalculator[1] = calcFunc
	stats.performs = performs
	return stats
end

local function measureUniques()
	local items = { }
	for _, item in pairs(mainObject.uniqueDB.list) do
		table.insert(items, item)
	end
	table.sort(items, function(a, b) return a.name < b.name end)
	local slotNames = { }
	for slotName in pairs(build.itemsTab.slots) do
		table.insert(slotNames, slotName)
	end
	table.sort(slotNames)
	local stats = newCallStats()
	local current
	local calcFunc = wrapCalcFunc(build.calcsTab:GetMiscCalculator(), stats, function() return current end)
	resetCounters()
	local started = os.clock()
	for _, item in ipairs(items) do
		for _, slotName in ipairs(slotNames) do
			local slot = build.itemsTab.slots[slotName]
			if build.itemsTab:IsItemValidForSlot(item, slotName) and not slot.inactive then
				local override = item.base.flask and { toggleFlask = item } or item.base.tincture and { toggleTincture = item } or { repSlotName = slotName, repItem = item }
				current = item.name .. " (" .. slotName .. ")"
				pcall(calcFunc, override, false)
				break
			end
		end
	end
	stats.seconds = os.clock() - started
	stats.performs = performs
	return stats
end

-- Predicted value of each ailment the main skill inflicts, with what it is made of. Solved from scratch (no previous
-- solution), so the solver's evaluations are those of a first calculation of the build.
local function predictedValues()
	build.ailmentDefaults = nil
	resetCounters()
	rebuild()
	local coldEvaluations = solverEvaluations
	local output = build.calcsTab.mainOutput
	local hand = output.MainHand or output
	local values, ailments = { }, { }
	for _, entry in ipairs(calcs.ailmentDefaultVars) do
		local a = entry.ailment
		if output[a .. "EffectiveAverage"] then
			values[a] = build.ailmentDefaults and build.ailmentDefaults[entry.value] or 0
			ailments[a] = {
				value = values[a], average = output[a .. "EffectiveAverage"], uptime = output[a .. "EffectiveUptime"],
				cap = output["Maximum" .. a], floor = output[a .. "PermanentEffect"], hitMinimum = output[a .. "HitMinimumBase"],
				duration = hand[a .. "Duration"] or output[a .. "Duration"],
				chanceOnHit = hand[a .. "ChanceOnHit"] or output[a .. "ChanceOnHit"],
				chanceOnCrit = hand[a .. "ChanceOnCrit"] or output[a .. "ChanceOnCrit"],
				effectMod = hand[a .. "EffectMod"] or output[a .. "EffectMod"],
			}
		end
	end
	return values, output.CombinedDPS or 0, build.ailmentDefaultsUnsettled or false, ailments, coldEvaluations, output.CritChance or hand.CritChance
end

local function benchBuild(id)
	local file = io.open(benchDir .. "/builds/" .. id .. ".xml", "r")
	local xml = file:read("*a")
	file:close()
	loadBuildFromXML(xml, id)
	local input = build.configTab.input
	for _, entry in ipairs(calcs.ailmentDefaultVars) do
		input[entry.check] = true
		input[entry.value] = nil
	end

	-- Predicted values against an Uber and a Pinnacle boss
	input.enemyIsBoss = "Uber"
	local uberValues, uberDPS, uberUnsettled, uberAilments, uberCold, uberCrit = predictedValues()
	input.enemyIsBoss = "Pinnacle"
	local pinnacleValues, pinnacleDPS, pinnacleUnsettled, pinnacleAilments, pinnacleCold, pinnacleCrit = predictedValues()

	local skill = build.calcsTab.mainEnv.player.mainSkill.activeEffect.grantedEffect.name
	local record = {
		id = id, name = builds[id] or id, skill = skill,
		pinnacle = { predicted = pinnacleValues, dps = pinnacleDPS, unsettled = pinnacleUnsettled, ailments = pinnacleAilments, coldEvaluations = pinnacleCold, critChance = pinnacleCrit },
		uber = { predicted = uberValues, dps = uberDPS, unsettled = uberUnsettled, ailments = uberAilments, coldEvaluations = uberCold, critChance = uberCrit },
	}

	-- Costs, with the Pinnacle predictions typed in, then left empty
	for _, mode in ipairs({ "typed", "predicted" }) do
		for _, entry in ipairs(calcs.ailmentDefaultVars) do
			input[entry.value] = (mode == "typed" and pinnacleValues[entry.ailment]) or nil
		end
		rebuild()
		local node = measureNodePower()
		node.solverEvaluations, node.solves, node.unsettled = solverEvaluations, solves, unsettled
		node.trace = _G.AILMENT_TRACE and _G.AILMENT_TRACE.data and _G.AILMENT_TRACE.data()
		local uniques = measureUniques()
		uniques.solverEvaluations, uniques.solves, uniques.unsettled = solverEvaluations, solves, unsettled
		uniques.trace = _G.AILMENT_TRACE and _G.AILMENT_TRACE.data and _G.AILMENT_TRACE.data()
		record[mode] = { node = node, uniques = uniques }
	end
	record.ratioNodePower = record.predicted.node.performs / math.max(record.typed.node.performs, 1)
	record.ratioUniques = record.predicted.uniques.performs / math.max(record.typed.uniques.performs, 1)

	-- Short report in the job log and summary; the consolidated report is built from the JSON
	local parts = { }
	for ailment, value in pairs(pinnacleValues) do
		table.insert(parts, string.format("%s %.2f", ailment, value))
	end
	table.sort(parts)
	report(string.format("### %s %s", id, builds[id] or ""))
	report(string.format("Main skill: %s. Predicted (Pinnacle): %s. Node power x%.2f, uniques list x%.2f.",
		skill, #parts > 0 and table.concat(parts, ", ") or "none", record.ratioNodePower, record.ratioUniques))
	report("")

	os.execute('mkdir -p "' .. resultDir .. '" 2>/dev/null || mkdir "' .. resultDir .. '" 2>nul')
	local json = toJSON(record)
	print("BENCH_JSON " .. json)
	local out = io.open(resultDir .. "/" .. id .. ".json", "w")
	if out then
		out:write(json)
		out:close()
	end
end

describe("Default ailment effects benchmark", function()
	it("measures the cost of predicted ailments", function()
		local selected = os.getenv("BENCH_BUILD")
		local ids = { }
		for id in pairs(builds) do
			if not selected or selected == "" or selected == id then
				table.insert(ids, id)
			end
		end
		table.sort(ids)
		for _, id in ipairs(ids) do
			benchBuild(id)
		end
	end)
end)
