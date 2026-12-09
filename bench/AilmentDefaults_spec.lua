-- Benchmark of the default effects of non-damaging ailments (see TEST.md at the root of the branch).
-- For each build, against a Pinnacle boss, with every ailment checked in the configuration, it measures:
-- - the predicted ailments, and whether they settled;
-- - the node power map (Full DPS, nodes at most 5 points away) and the uniques list (each unique in its first valid
--   slot), once with the predicted values typed in (no prediction, PoB's usual cost) and once left empty (predicted).
-- Costs are counted, not timed: calls to calcs.perform, and full evaluations made by the solver.
-- BENCH_BUILD selects one build file of bench/builds (all of them by default). Results go to stdout and, on GitHub
-- Actions, to the job summary.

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

local summaryPath = os.getenv("GITHUB_STEP_SUMMARY")
local function report(line)
	print(line)
	if summaryPath then
		local f = io.open(summaryPath, "a")
		if f then
			f:write(line, "\n")
			f:close()
		end
	end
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
	resetCounters()
	tab:PowerBuilder()
	return performs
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
	local calcFunc = build.calcsTab:GetMiscCalculator()
	resetCounters()
	local count = 0
	for _, item in ipairs(items) do
		for _, slotName in ipairs(slotNames) do
			local slot = build.itemsTab.slots[slotName]
			if build.itemsTab:IsItemValidForSlot(item, slotName) and not slot.inactive then
				local override = item.base.flask and { toggleFlask = item } or item.base.tincture and { toggleTincture = item } or { repSlotName = slotName, repItem = item }
				if pcall(calcFunc, override, false) then
					count = count + 1
				end
				break
			end
		end
	end
	return performs, count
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
	input.enemyIsBoss = "Pinnacle"
	rebuild()

	local output = build.calcsTab.mainOutput
	local predicted, parts = { }, { }
	for _, entry in ipairs(calcs.ailmentDefaultVars) do
		if output[entry.ailment .. "EffectiveAverage"] then
			predicted[entry.value] = build.ailmentDefaults and build.ailmentDefaults[entry.value] or 0
			table.insert(parts, string.format("%s %.2f", entry.ailment, predicted[entry.value]))
		end
	end
	local skill = build.calcsTab.mainEnv.player.mainSkill.activeEffect.grantedEffect.name
	local record = { id = id, name = builds[id] or id, skill = skill, predicted = predicted, unsettledAtLoad = build.ailmentDefaultsUnsettled or false }
	report(string.format("### %s %s", id, builds[id] or ""))
	report(string.format("Main skill: %s. Predicted (Pinnacle): %s%s.", skill, #parts > 0 and table.concat(parts, ", ") or "none", build.ailmentDefaultsUnsettled and " (did not settle)" or ""))
	report("")
	report("| Mode | Node power: perform calls | Uniques list: perform calls | Solver evaluations | Solves | Unsettled |")
	report("|---|---|---|---|---|---|")

	local results = { }
	for _, mode in ipairs({ "typed", "predicted" }) do
		for _, entry in ipairs(calcs.ailmentDefaultVars) do
			input[entry.value] = (mode == "typed" and predicted[entry.value]) or nil
		end
		rebuild()
		local nodePerforms = measureNodePower()
		local nodeSolver, nodeSolves, nodeUnsettled = solverEvaluations, solves, unsettled
		local nodeTrace = _G.AILMENT_TRACE and _G.AILMENT_TRACE.summary()
		local uniquePerforms, uniqueCount = measureUniques()
		local uniqueTrace = _G.AILMENT_TRACE and _G.AILMENT_TRACE.summary()
		results[mode] = { node = nodePerforms, uniques = uniquePerforms, uniqueCount = uniqueCount, solverEvaluations = nodeSolver + solverEvaluations, solves = nodeSolves + solves, unsettled = nodeUnsettled + unsettled }
		report(string.format("| %s | %d | %d (%d uniques) | %d | %d | %d |", mode, nodePerforms, uniquePerforms, uniqueCount, nodeSolver + solverEvaluations, nodeSolves + solves, nodeUnsettled + unsettled))
		if mode == "predicted" and nodeTrace then
			results.trace = { node = nodeTrace, uniques = uniqueTrace }
		end
	end
	report("")
	report(string.format("Cost of the prediction (predicted / typed): node power x%.2f, uniques list x%.2f.",
		results.predicted.node / math.max(results.typed.node, 1), results.predicted.uniques / math.max(results.typed.uniques, 1)))
	if results.trace then
		report("")
		report("Trace, node power: " .. results.trace.node)
		report("Trace, uniques list: " .. results.trace.uniques)
	end
	report("")
	record.typed, record.predictedMode, record.trace = results.typed, results.predicted, results.trace
	record.ratioNodePower = results.predicted.node / math.max(results.typed.node, 1)
	record.ratioUniques = results.predicted.uniques / math.max(results.typed.uniques, 1)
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
