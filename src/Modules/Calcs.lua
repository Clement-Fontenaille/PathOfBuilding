-- Path of Building
--
-- Module: Calcs
-- Manages the calculation system.
--
local pairs = pairs
local ipairs = ipairs
local t_insert = table.insert
local s_format = string.format
local m_min = math.min
local m_max = math.max
local m_ceil = math.ceil
local m_floor = math.floor
local m_abs = math.abs

---@class Calcs
local calcs = require("Modules.CalcBase")
calcs.breakdownModule = "Modules.CalcBreakdown"
require("Modules.CalcSetup")
require("Modules.CalcPerform")
require("Modules.CalcActiveSkill")
require("Modules.CalcDefence")
require("Modules.CalcOffence")
require("Modules.CalcTriggers")
require("Modules.CalcMirages")

-- Get the average value of a table -- note this is unused
function math.average(t)
	local sum = 0
	local count = 0
	for k,v in pairs(t) do
		if type(v) == 'number' then
			sum = sum + v
			count = count + 1
		end
	end
	return (sum / count)
end

-- Print various tables to the console
local function infoDump(env)
	if env.modDB.parent then
		env.modDB.parent:Print()
	end
	env.modDB:Print()
	if env.minion then
		ConPrintf("=== Minion Mod DB ===")
		env.minion.modDB:Print()
	end
	ConPrintf("=== Enemy Mod DB ===")
	env.enemyDB:Print()
	local mainSkill = env.minion and env.minion.mainSkill or env.player.mainSkill
	ConPrintf("=== Main Skill ===")
	for _, skillEffect in ipairs(mainSkill.effectList) do
		ConPrintf("%s %d/%d", skillEffect.grantedEffect.name, skillEffect.level, skillEffect.quality)
	end
	ConPrintf("=== Main Skill Flags ===")
	ConPrintf("Mod: %s", modLib.formatFlags(mainSkill.skillCfg.flags, ModFlag))
	ConPrintf("Keyword: %s", modLib.formatFlags(mainSkill.skillCfg.keywordFlags, KeywordFlag))
	ConPrintf("=== Main Skill Mods ===")
	mainSkill.skillModList.parent:Print()
	mainSkill.skillModList:Print()
	ConPrintf("=== Main Skill Data ===")
	prettyPrintTable(mainSkill.skillData)
	ConPrintf("== Aux Skills ==")
	for i, aux in ipairs(env.auxSkillList) do
		ConPrintf("Skill #%d:", i)
		for _, skillEffect in ipairs(aux.effectList) do
			ConPrintf("  %s %d/%d", skillEffect.grantedEffect.name, skillEffect.level, skillEffect.quality)
		end
	end
	ConPrintf("== Output Table ==")
	prettyPrintTable(env.player.output)
end


---@class CalcOverride
---@field spec PassiveSpec?
---@field addNodes table<Node|number, boolean>? A set of passive nodes. Only keyed by node id for anointed nodes.
---@field removeNodes table<Node|number, boolean>? A set of passive nodes. Only keyed by node id for anointed nodes.
---@field repSlotName string? The name of the replaced item slot
---@field repItem Item?
---@field toggleFlask Item? Item object used as a table key.
---@field toggleTincture Item? Item object used as a table key.
---@field conditions string[]?
---@field extraJewelFuncs ModList?

-- Non-damaging ailments whose effect may be left empty in the configuration
local ailmentDefaultVars = {
	{ ailment = "Shock", check = "conditionEnemyShocked", value = "conditionShockEffect" },
	{ ailment = "Chill", check = "conditionEnemyChilled", value = "conditionEnemyChilledEffect" },
	{ ailment = "Scorch", check = "conditionEnemyScorched", value = "conditionScorchedEffect" },
	{ ailment = "Brittle", check = "conditionEnemyBrittle", value = "conditionBrittleEffect" },
	{ ailment = "Sap", check = "conditionEnemySapped", value = "conditionSapEffect" },
}
calcs.ailmentDefaultVars = ailmentDefaultVars

---Solves x = effect(x) on [0, cap], where effect(x) is the average strongest ailment computed with the ailment at x.
---Secant steps on the last two results, kept inside a bracket [low, high] with effect(low) >= low >= ... high > effect(high):
---the cap guarantees a crossing, since effect(0) >= 0 and effect(cap) <= cap. The first step from x is effect(x).
---A warm start (`start`, the previous solution) is only trusted while the measured slope of the effect stays under 1,
---which makes the crossing unique; otherwise the search restarts from an unaffected enemy (x = 0), whose first crossing
---is the one reached in a fight.
---@param effectAt fun(x: number): number?, number? @average effect and cap with the ailment at x; nil if not inflicted
---The value returned is the last one evaluated, so that its calculation can be reused.
---@param step number @resolution of the solution
---@param start number? @previous solution
---@param hint table? @{ x, g }: a nearby result, used only for the slope of the first secant step from `start`
---@return number? value
local function solveAilmentFixedPoint(effectAt, step, start, hint)
	local cap
	local function gap(x)
		local effect, maximum = effectAt(x)
		if not effect then
			return nil
		end
		cap = maximum
		return m_min(effect, maximum) - x
	end
	local function search(x, warm, seed)
		local g = gap(x)
		if not g then
			return nil
		end
		local low, high = 0, cap
		local xPrev, gPrev
		if seed and seed.x ~= x then
			xPrev, gPrev = seed.x, seed.g
		end
		for _ = 1, 30 do
			if m_abs(g) < step then
				return x
			end
			if g >= 0 then
				low = x
			else
				high = x
			end
			if high - low < step then
				return low
			end
			local nextX
			if xPrev and g ~= gPrev then
				-- g = effect - x: a non-negative slope of g means the effect grows at least as fast as x
				if warm and not seed and (g - gPrev) / (x - xPrev) >= 0 then
					return nil, true
				end
				nextX = x - g * (x - xPrev) / (g - gPrev)
			else
				nextX = x + g
			end
			if not (nextX > low and nextX <= high) then
				nextX = (low + high) / 2
			end
			xPrev, gPrev, x, seed = x, g, nextX, nil
			g = gap(x)
			if not g then
				return nil
			end
		end
		return low
	end
	if start and start > 0 then
		local value, restart = search(start, true, hint)
		if not restart then
			return value
		end
	end
	return (search(0, false))
end

-- Trace for the benchmark (test/ailment-cap4-trace): what stopping after 4 fused steps would save, and what it would
-- cost in precision. It does not change any result.
local trace
_G.AILMENT_TRACE = {
	reset = function()
		trace = { solves = 0, spent = 0, capped = 0, errors = { }, dps = { } }
	end,
	data = function()
		local function quantile(list, q)
			if not list[1] then
				return 0
			end
			local sorted = copyTable(list, true)
			table.sort(sorted)
			return sorted[m_max(1, m_ceil(#sorted * q))]
		end
		return {
			solves = trace.solves, spent = trace.spent, capped = trace.capped, cut = #trace.errors,
			errorMedian = quantile(trace.errors, 0.5), errorMax = quantile(trace.errors, 1),
			dpsMedian = quantile(trace.dps, 0.5), dps95 = quantile(trace.dps, 0.95), dpsMax = quantile(trace.dps, 1),
		}
	end,
	summary = function()
		local function quantile(list, q)
			if not list[1] then
				return 0
			end
			table.sort(list)
			return list[m_max(1, m_ceil(#list * q))]
		end
		local errors, dps = copyTable(trace.errors, true), copyTable(trace.dps, true)
		return s_format("4-step stop: %d solves, %d -> %d evaluations (-%.1f%%); %d solves cut short: error median %.3f, max %.3f point; DPS median %.3f%%, 95th percentile %.3f%%, max %.3f%%",
			trace.solves, trace.spent, trace.capped, trace.spent > 0 and (1 - trace.capped / trace.spent) * 100 or 0,
			#errors, quantile(errors, 0.5), quantile(errors, 1), quantile(dps, 0.5) * 100, quantile(dps, 0.95) * 100, quantile(dps, 1) * 100)
	end,
}
_G.AILMENT_TRACE.reset()

---Default effects of the non-damaging ailments that the configuration sets on the enemy without a value.
---The default is the average strongest ailment inflicted by the main skill (calcs.offence, <Ailment>EffectiveAverage),
---at the value where it reproduces itself: the ailment makes the hits bigger, which makes the ailment stronger. Each
---recalculation is solved once (CalcsTab:BuildOutput), and each comparison at its own equilibrium. Coupled ailments are
---solved in turn, until no value moves by more than the resolution; if a round moves them no less than the previous one,
---the ailments pull against each other and the moves are damped.
---@param build Build
---@param override CalcOverride?
---@param start table<string, number>? @previous solution, as a warm start
---@return table<string, number>? @effect per configuration variable, nil when no ailment is left to default
---@return table? @the last calculation (env and cached databases from calcs.initEnv), when it was made with exactly
---these values and can stand for the final calculation
---@return boolean @whether the values settled
function calcs.solveAilmentDefaults(build, override, start)
	local input = build.configTab.input
	local active = { }
	for _, entry in ipairs(ailmentDefaultVars) do
		if input[entry.check] and input[entry.value] == nil then
			t_insert(active, entry)
		end
	end
	if not active[1] then
		return nil, nil, true
	end
	-- Start from the previous solution: each ailment is then solved with the others already near their own
	local values = { }
	for _, entry in ipairs(active) do
		values[entry.value] = start and start[entry.value] or 0
	end
	-- The default is a time average, solved to a hundredth of the step the game rounds each effect to
	local function resolution(entry)
		return 10 ^ -(data.nonDamagingAilment[entry.ailment].precision or 0) / 100
	end
	local last
	local function sameValues(trial)
		for var, value in pairs(values) do
			if trial[var] ~= value then
				return false
			end
		end
		return true
	end
	-- Calculation with the given values. Every calculation of this solve is kept, so that returning to one costs
	-- nothing; the last one can also stand for the final calculation.
	local evaluated = { }
	local function evaluate(trial)
		for _, done in ipairs(evaluated) do
			local repeated = true
			for var, value in pairs(trial) do
				if done.values[var] ~= value then
					repeated = false
					break
				end
			end
			if repeated then
				last = done
				return done.env.player.output
			end
		end
		local trialOverride = copyTable(override or { }, true)
		trialOverride.ailmentDefaults = trial
		local env, cachedPlayerDB, cachedEnemyDB, cachedMinionDB = calcs.initEnv(build, "CALCULATOR", trialOverride)
		-- Trigger-source calculations shared by the main and Full DPS passes, should this calculation be reused
		env.triggerSourceCache = { }
		calcs.perform(env)
		last = { values = trial, env = env, cachedPlayerDB = cachedPlayerDB, cachedEnemyDB = cachedEnemyDB, cachedMinionDB = cachedMinionDB }
		t_insert(evaluated, last)
		return env.player.output
	end
	local function effectAt(entry, x)
		local trial = copyTable(values, true)
		trial[entry.value] = x
		local output = evaluate(trial)
		return output[entry.ailment.."EffectiveAverage"], output["Maximum"..entry.ailment] or data.nonDamagingAilment[entry.ailment].max
	end
	-- A single calculation gives the average of every ailment, so every ailment moves at each calculation: each takes a
	-- secant step on its own last two results, the others having moved too, so that their effect on it is measured at
	-- each step. The first calculation checks the previous solution. The largest remaining move, as a share of each
	-- ailment's cap (a scale common to all ailments), must shrink at every calculation; otherwise, or after 12 steps,
	-- the ailments are solved in turn below, from the closest values found and seeded with the last two results.
	local function gaps(output)
		local gap, worst, settledAll = { }, 0, true
		for _, entry in ipairs(active) do
			local cap = output["Maximum"..entry.ailment] or data.nonDamagingAilment[entry.ailment].max
			gap[entry.value] = m_min(output[entry.ailment.."EffectiveAverage"] or 0, cap) - values[entry.value]
			worst = m_max(worst, m_abs(gap[entry.value]) / cap)
			if m_abs(gap[entry.value]) >= resolution(entry) then
				settledAll = false
			end
		end
		return gap, worst, settledAll
	end
	-- Trace: the fused points calculated, and what a stop after 4 fused steps would have returned (the closest of the
	-- first five points) against the final value
	local path = { }
	local function find(vals)
		for _, done in ipairs(evaluated) do
			local same = true
			for var, value in pairs(vals) do
				if done.values[var] ~= value then
					same = false
					break
				end
			end
			if same then
				return done
			end
		end
	end
	local function record(finalValues)
		local spent = #evaluated
		trace.solves = trace.solves + 1
		trace.spent = trace.spent + spent
		trace.capped = trace.capped + m_min(spent, 5)
		if spent <= 5 or not path[1] then
			return
		end
		local best
		for i = 1, m_min(5, #path) do
			if not best or path[i].worst < best.worst then
				best = path[i]
			end
		end
		local err = 0
		for var, value in pairs(finalValues) do
			err = m_max(err, m_abs(best.values[var] - value))
		end
		t_insert(trace.errors, err)
		local final, stopped = find(finalValues), find(best.values)
		if final and stopped then
			local a, b = stopped.env.player.output.CombinedDPS or 0, final.env.player.output.CombinedDPS or 0
			t_insert(trace.dps, b ~= 0 and m_abs(a / b - 1) or 0)
		end
	end
	local hints = { }
	do
		local gap, worst, settledAll = gaps(evaluate(copyTable(values, true)))
		t_insert(path, { values = copyTable(values, true), worst = worst })
		if settledAll then
			record(values)
			return values, last, true
		end
		local previous = { }
		for step = 1, 12 do
			local nextValues = { }
			for _, entry in ipairs(active) do
				local x, g = values[entry.value], gap[entry.value]
				local before = previous[entry.value]
				local nextX = x + g
				if before and g ~= before.g then
					nextX = x - g * (x - before.x) / (g - before.g)
				end
				nextValues[entry.value] = m_max(nextX, 0)
				previous[entry.value] = { x = x, g = g }
			end
			local kept = copyTable(values, true)
			values = nextValues
			local nextGap, nextWorst, nextSettled = gaps(evaluate(copyTable(values, true)))
			t_insert(path, { values = copyTable(values, true), worst = nextWorst })
			if nextSettled then
				record(values)
				return values, last, true
			end
			if nextWorst >= worst then
				-- Restart from the better point (already calculated), seeded with the slope through the other
				for _, entry in ipairs(active) do
					hints[entry.value] = { x = values[entry.value], g = nextGap[entry.value] }
				end
				values = kept
				break
			end
			if step == 12 then
				for _, entry in ipairs(active) do
					hints[entry.value] = { x = previous[entry.value].x, g = previous[entry.value].g }
				end
			end
			gap, worst = nextGap, nextWorst
		end
	end
	-- Each round solves every ailment with the others at their current values. A single ailment is settled by its own
	-- solve. Coupled ailments settle when no value moves by a full resolution step; a round that moves them no less than
	-- the previous one means they pull against each other, so each value then only goes part of the way to its solution
	-- (half, then a quarter...), which averages the values of the last rounds.
	local settled = not active[2]
	local damping, lastMove = 1, nil
	for _ = 1, 20 do
		local move = 0
		for _, entry in ipairs(active) do
			local step = resolution(entry)
			local current = values[entry.value]
			local value = solveAilmentFixedPoint(function(x) return effectAt(entry, x) end, step, current, hints[entry.value]) or 0
			hints[entry.value] = nil
			move = m_max(move, m_abs(value - current) / step)
			values[entry.value] = current + damping * (value - current)
		end
		if not active[2] or move < 1 then
			settled = true
			break
		end
		if lastMove and move >= lastMove then
			damping = damping / 2
		end
		lastMove = move
	end
	-- A value solved at 0 is kept: the ailment is still defaulted, which tells calcs.perform not to apply minimums of
	-- your hits as if they were permanent sources
	record(values)
	if last and not sameValues(last.values) then
		last = nil
	end
	return values, last, settled
end

-- Get calculator for other changes (adding/removing nodes, items, gems, etc)
---@param build Build
---@return fun(override?: CalcOverride, useFullDPS?: boolean): Output calcFunc
---@return Output output
function calcs.getMiscCalculator(build)
	-- Run base calculation pass, with the default ailment effects solved by CalcsTab:BuildOutput
	local baseDefaults = build.ailmentDefaults
	local baseOverride = { ailmentDefaults = baseDefaults }
	local env, cachedPlayerDB, cachedEnemyDB, cachedMinionDB = calcs.initEnv(build, "CALCULATOR", baseOverride)
	calcs.perform(env)
	local fullDPS = calcs.calcFullDPS(build, "CALCULATOR", baseOverride, { cachedPlayerDB = cachedPlayerDB, cachedEnemyDB = cachedEnemyDB, cachedMinionDB = cachedMinionDB, env = nil})
	local usedFullDPS = #fullDPS.skills > 0
	if usedFullDPS then
		env.player.output.SkillDPS = fullDPS.skills
		env.player.output.FullDPS = fullDPS.combinedDPS
		env.player.output.FullDotDPS = fullDPS.TotalDotDPS
	end
	return function(override, useFullDPS)
		-- Each compared change is calculated at its own ailment equilibrium
		local defaults, solved = calcs.solveAilmentDefaults(build, override, baseDefaults)
		if defaults then
			override = copyTable(override or { }, true)
			override.ailmentDefaults = defaults
		end
		local env, cachedPlayerDB, cachedEnemyDB, cachedMinionDB
		if solved then
			-- The solver's last calculation was made with exactly these values: it is this override's calculation
			env, cachedPlayerDB, cachedEnemyDB, cachedMinionDB = solved.env, solved.cachedPlayerDB, solved.cachedEnemyDB, solved.cachedMinionDB
		else
			env, cachedPlayerDB, cachedEnemyDB, cachedMinionDB = calcs.initEnv(build, "CALCULATOR", override)
			-- Trigger-source calculations shared by this override's main and Full DPS passes
			env.triggerSourceCache = { }
			calcs.perform(env)
		end
		local mainUUID = cacheSkillUUID(env.player.mainSkill, env)
		local mainEntry = GlobalCache.cachedData["CALCULATOR"][mainUUID]
		if mainEntry and mainEntry.Env == env then
			env.triggerSourceCache[mainUUID] = mainEntry
		end
		if (useFullDPS ~= false or build.viewMode == "TREE") and usedFullDPS then
			-- prevent upcoming calculation from using Cached Data and thus forcing it to re-calculate new FullDPS roll-up 
			-- without this, FullDPS increase/decrease when for node/item/gem comparison would be all 0 as it would be comparing
			-- A with A (due to cache reuse) instead of A with B
			local fullDPS = calcs.calcFullDPS(build, "CALCULATOR", override, { cachedPlayerDB = cachedPlayerDB, cachedEnemyDB = cachedEnemyDB, cachedMinionDB = cachedMinionDB, env = nil, triggerSourceCache = env.triggerSourceCache })
			env.player.output.SkillDPS = fullDPS.skills
			env.player.output.FullDPS = fullDPS.combinedDPS
			env.player.output.FullDotDPS = fullDPS.TotalDotDPS
		end
		return env.player.output
	end, env.player.output
end

local function getActiveSkillCount(activeSkill)
	if not activeSkill.socketGroup then
		return 1, true
	elseif activeSkill.socketGroup.groupCount then
		return activeSkill.socketGroup.groupCount, true
	else
		local gemList = activeSkill.socketGroup.gemList
		for _, gemData in pairs(gemList) do
			if gemData.gemData then
				if gemData.gemData.vaalGem then
					if activeSkill.activeEffect.grantedEffect == gemData.gemData.grantedEffectList[1] then
						return gemData.count or 1,  gemData.enableGlobal1 == true
					elseif activeSkill.activeEffect.grantedEffect == gemData.gemData.grantedEffectList[2] then
						return gemData.count or 1,  gemData.enableGlobal2 == true
					end
				else
					if (activeSkill.activeEffect.grantedEffect == gemData.gemData.grantedEffect and not gemData.gemData.grantedEffect.support) or (activeSkill.activeEffect.grantedEffect == gemData.gemData.secondaryGrantedEffect) then
						return gemData.count or 1, true
					end
				end
			end
		end
	end
	return 1, true
end

function calcs.calcFullDPS(build, mode, override, specEnv)
	local fullEnv, cachedPlayerDB, cachedEnemyDB, cachedMinionDB = calcs.initEnv(build, mode, override, specEnv)
	fullEnv.triggerSourceCache = mode == "CALCULATOR" and (specEnv and specEnv.triggerSourceCache or { }) or nil
	local usedEnv = nil

	local fullDPS = {
		combinedDPS = 0,
		TotalDotDPS = 0,
		skills = { },
		TotalPoisonDPS = 0,
		causticGroundDPS = 0,
		impaleDPS = 0,
		igniteDPS = 0,
		burningGroundDPS = 0,
		bleedDPS = 0,
		corruptingBloodDPS = 0,
		decayDPS = 0,
		dotDPS = 0,
		cullingMulti = 0
	}

	local bleedSource = ""
	local corruptingBloodSource = ""
	local igniteSource = ""
	local burningGroundSource = ""
	local causticGroundSource = ""
	
	for _, activeSkill in ipairs(fullEnv.player.activeSkillList) do
		if activeSkill.socketGroup and activeSkill.socketGroup.includeInFullDPS then
			local activeSkillCount, enabled = getActiveSkillCount(activeSkill)
			if enabled then
				fullEnv.player.mainSkill = activeSkill
				calcs.perform(fullEnv, true)
				usedEnv = fullEnv
				local minionName = nil
				if activeSkill.minion or usedEnv.minion then
					if usedEnv.minion.output.TotalDPS and usedEnv.minion.output.TotalDPS > 0 then
						minionName = (activeSkill.minion and activeSkill.minion.minionData.name..": ") or (usedEnv.minion and usedEnv.minion.minionData.name..": ") or ""
						t_insert(fullDPS.skills, { name = activeSkill.activeEffect.grantedEffect.name, dps = usedEnv.minion.output.TotalDPS, count = activeSkillCount, trigger = activeSkill.infoTrigger, skillPart = minionName..activeSkill.skillPartName })
						fullDPS.combinedDPS = fullDPS.combinedDPS + usedEnv.minion.output.TotalDPS * activeSkillCount
					end
					if usedEnv.minion.output.BleedDPS and usedEnv.minion.output.BleedDPS > fullDPS.bleedDPS then
						fullDPS.bleedDPS = usedEnv.minion.output.BleedDPS
						bleedSource = activeSkill.activeEffect.grantedEffect.name
					end
					if usedEnv.minion.output.IgniteDPS and usedEnv.minion.output.IgniteDPS > fullDPS.igniteDPS then
						fullDPS.igniteDPS = usedEnv.minion.output.IgniteDPS
						igniteSource = activeSkill.activeEffect.grantedEffect.name
					end
					if usedEnv.minion.output.PoisonDPS and usedEnv.minion.output.PoisonDPS > 0 then
						fullDPS.TotalPoisonDPS = fullDPS.TotalPoisonDPS + usedEnv.minion.output.TotalPoisonDPS * activeSkillCount
					end
					if usedEnv.minion.output.ImpaleDPS and usedEnv.minion.output.ImpaleDPS > 0 then
						fullDPS.impaleDPS = fullDPS.impaleDPS + usedEnv.minion.output.ImpaleDPS * activeSkillCount
					end
					if usedEnv.minion.output.DecayDPS and usedEnv.minion.output.DecayDPS > 0 then
						fullDPS.decayDPS = fullDPS.decayDPS + usedEnv.minion.output.DecayDPS
					end
					if usedEnv.minion.output.TotalDot and usedEnv.minion.output.TotalDot > 0 then
						fullDPS.dotDPS = fullDPS.dotDPS + usedEnv.minion.output.TotalDot
					end
					if usedEnv.minion.output.CullMultiplier and usedEnv.minion.output.CullMultiplier > 1 and usedEnv.minion.output.CullMultiplier > fullDPS.cullingMulti then
						fullDPS.cullingMulti = usedEnv.minion.output.CullMultiplier
					end
					-- This is a fix to prevent skills such as Absolution or Dominating Blow from being counted multiple times when increasing minions count
					if (activeSkill.activeEffect.grantedEffect.name:match("Absolution") and fullEnv.modDB:Flag(false, "Condition:AbsolutionSkillDamageCountedOnce"))
						or (activeSkill.activeEffect.grantedEffect.name:match("Dominating Blow") and fullEnv.modDB:Flag(false, "Condition:DominatingBlowSkillDamageCountedOnce"))
						or (activeSkill.activeEffect.grantedEffect.name:match("Holy Strike") and fullEnv.modDB:Flag(false, "Condition:HolyStrikeSkillDamageCountedOnce"))then
						activeSkillCount = 1
						activeSkill.infoMessage2 = "Skill Damage"
					end
				end

				if activeSkill.mirage then
					local mirageCount = (activeSkill.mirage.count or 1) * activeSkillCount
					if activeSkill.mirage.output.TotalDPS and activeSkill.mirage.output.TotalDPS > 0 then
						t_insert(fullDPS.skills, { name = activeSkill.mirage.name .. " (Mirage)", dps = activeSkill.mirage.output.TotalDPS, count = mirageCount, trigger = activeSkill.mirage.infoTrigger, skillPart = activeSkill.mirage.skillPartName })
						fullDPS.combinedDPS = fullDPS.combinedDPS + activeSkill.mirage.output.TotalDPS * mirageCount
					end
					if activeSkill.mirage.output.BleedDPS and activeSkill.mirage.output.BleedDPS > fullDPS.bleedDPS then
						fullDPS.bleedDPS = activeSkill.mirage.output.BleedDPS
						bleedSource = activeSkill.activeEffect.grantedEffect.name .. " (Mirage)"
					end
					if activeSkill.mirage.output.IgniteDPS and activeSkill.mirage.output.IgniteDPS > fullDPS.igniteDPS then
						fullDPS.igniteDPS = activeSkill.mirage.output.IgniteDPS
						igniteSource = activeSkill.activeEffect.grantedEffect.name .. " (Mirage)"
					end
					if activeSkill.mirage.output.PoisonDPS and activeSkill.mirage.output.PoisonDPS > 0 then
						fullDPS.TotalPoisonDPS = fullDPS.TotalPoisonDPS + activeSkill.mirage.output.TotalPoisonDPS * mirageCount
					end
					if activeSkill.mirage.output.ImpaleDPS and activeSkill.mirage.output.ImpaleDPS > 0 then
						fullDPS.impaleDPS = fullDPS.impaleDPS + activeSkill.mirage.output.ImpaleDPS * mirageCount
					end
					if activeSkill.mirage.output.DecayDPS and activeSkill.mirage.output.DecayDPS > 0 then
						fullDPS.decayDPS = fullDPS.decayDPS + activeSkill.mirage.output.DecayDPS
					end
					if activeSkill.mirage.output.TotalDot and activeSkill.mirage.output.TotalDot > 0 and (activeSkill.skillFlags.DotCanStack or (usedEnv.player.output.TotalDot and usedEnv.player.output.TotalDot == 0)) then
						fullDPS.dotDPS = fullDPS.dotDPS + activeSkill.mirage.output.TotalDot * (activeSkill.skillFlags.DotCanStack and mirageCount or 1)
					end
					if activeSkill.mirage.output.CullMultiplier and activeSkill.mirage.output.CullMultiplier > 1 and activeSkill.mirage.output.CullMultiplier > fullDPS.cullingMulti then
						fullDPS.cullingMulti = activeSkill.mirage.output.CullMultiplier
					end
					if activeSkill.mirage.output.BurningGroundDPS and activeSkill.mirage.output.BurningGroundDPS > fullDPS.burningGroundDPS then
						fullDPS.burningGroundDPS = activeSkill.mirage.output.BurningGroundDPS
						burningGroundSource = activeSkill.activeEffect.grantedEffect.name .. " (Mirage)"
					end
					if activeSkill.mirage.output.CausticGroundDPS and activeSkill.mirage.output.CausticGroundDPS > fullDPS.causticGroundDPS then
						fullDPS.causticGroundDPS = activeSkill.mirage.output.CausticGroundDPS
						causticGroundSource = activeSkill.activeEffect.grantedEffect.name .. " (Mirage)"
					end
				end

				if usedEnv.player.output.TotalDPS and usedEnv.player.output.TotalDPS > 0 then
					t_insert(fullDPS.skills, { name = activeSkill.activeEffect.grantedEffect.name, dps = usedEnv.player.output.TotalDPS, count = activeSkillCount, trigger = activeSkill.infoTrigger, skillPart = minionName and activeSkill.infoMessage2 or activeSkill.skillPartName })
					fullDPS.combinedDPS = fullDPS.combinedDPS + usedEnv.player.output.TotalDPS * activeSkillCount
				end
				if usedEnv.player.output.BleedDPS and usedEnv.player.output.BleedDPS > fullDPS.bleedDPS then
					fullDPS.bleedDPS = usedEnv.player.output.BleedDPS
					bleedSource = activeSkill.activeEffect.grantedEffect.name
				end
				if usedEnv.player.output.CorruptingBloodDPS and usedEnv.player.output.CorruptingBloodDPS > fullDPS.corruptingBloodDPS then
					fullDPS.corruptingBloodDPS = usedEnv.player.output.CorruptingBloodDPS
					corruptingBloodSource = activeSkill.activeEffect.grantedEffect.name
				end
				if usedEnv.player.output.IgniteDPS and usedEnv.player.output.IgniteDPS > fullDPS.igniteDPS then
					fullDPS.igniteDPS = usedEnv.player.output.IgniteDPS
					igniteSource = activeSkill.activeEffect.grantedEffect.name
				end
				if usedEnv.player.output.BurningGroundDPS and usedEnv.player.output.BurningGroundDPS > fullDPS.burningGroundDPS then
					fullDPS.burningGroundDPS = usedEnv.player.output.BurningGroundDPS
					burningGroundSource = activeSkill.activeEffect.grantedEffect.name
				end
				if usedEnv.player.output.PoisonDPS and usedEnv.player.output.PoisonDPS > 0 then
					fullDPS.TotalPoisonDPS = fullDPS.TotalPoisonDPS + usedEnv.player.output.TotalPoisonDPS * activeSkillCount
				end
				if usedEnv.player.output.CausticGroundDPS and usedEnv.player.output.CausticGroundDPS > fullDPS.causticGroundDPS then
					fullDPS.causticGroundDPS = usedEnv.player.output.CausticGroundDPS
					causticGroundSource = activeSkill.activeEffect.grantedEffect.name
				end
				if usedEnv.player.output.ImpaleDPS and usedEnv.player.output.ImpaleDPS > 0 then
					fullDPS.impaleDPS = fullDPS.impaleDPS + usedEnv.player.output.ImpaleDPS * activeSkillCount
				end
				if usedEnv.player.output.DecayDPS and usedEnv.player.output.DecayDPS > 0 then
					fullDPS.decayDPS = fullDPS.decayDPS + usedEnv.player.output.DecayDPS
				end
				if usedEnv.player.output.TotalDot and usedEnv.player.output.TotalDot > 0 then
					fullDPS.dotDPS = fullDPS.dotDPS + usedEnv.player.output.TotalDot * (activeSkill.skillFlags.DotCanStack and activeSkillCount or 1)
				end
				if usedEnv.player.output.CullMultiplier and usedEnv.player.output.CullMultiplier > 1 and usedEnv.player.output.CullMultiplier > fullDPS.cullingMulti then
					fullDPS.cullingMulti = usedEnv.player.output.CullMultiplier
				end

				-- Re-Build env calculator for new run
				local accelerationTbl = {
					nodeAlloc = true,
					requirementsItems = true,
					requirementsGems = true,
					skills = true,
					everything = true,
				}
				fullEnv, _, _, _ = calcs.initEnv(build, mode, override, { cachedPlayerDB = cachedPlayerDB, cachedEnemyDB = cachedEnemyDB, cachedMinionDB = cachedMinionDB, env = fullEnv, accelerate = accelerationTbl })
			end
		end
	end

	-- Re-Add ailment DPS components
	fullDPS.TotalDotDPS = 0
	if fullDPS.bleedDPS > 0 then
		t_insert(fullDPS.skills, { name = "Best Bleed DPS", dps = fullDPS.bleedDPS, count = 1, source = bleedSource })
		fullDPS.TotalDotDPS = fullDPS.TotalDotDPS + fullDPS.bleedDPS
	end
	if fullDPS.corruptingBloodDPS > 0 then
		t_insert(fullDPS.skills, { name = "Corrupting Blood DPS", dps = fullDPS.corruptingBloodDPS, count = 1, source = corruptingBloodSource })
		fullDPS.TotalDotDPS = fullDPS.TotalDotDPS + fullDPS.corruptingBloodDPS
	end
	if fullDPS.igniteDPS > 0 then
		t_insert(fullDPS.skills, { name = "Best Ignite DPS", dps = fullDPS.igniteDPS, count = 1, source = igniteSource })
		fullDPS.TotalDotDPS = fullDPS.TotalDotDPS + fullDPS.igniteDPS
	end
	if fullDPS.burningGroundDPS > 0 then
		t_insert(fullDPS.skills, { name = "Best Burning Ground DPS", dps = fullDPS.burningGroundDPS, count = 1, source = burningGroundSource })
		fullDPS.TotalDotDPS = fullDPS.TotalDotDPS + fullDPS.burningGroundDPS
	end
	if fullDPS.TotalPoisonDPS > 0 then
		fullDPS.TotalPoisonDPS = m_min(fullDPS.TotalPoisonDPS, data.misc.DotDpsCap)
		t_insert(fullDPS.skills, { name = "Full Poison DPS", dps = fullDPS.TotalPoisonDPS, count = 1 })
		fullDPS.TotalDotDPS = fullDPS.TotalDotDPS + fullDPS.TotalPoisonDPS
	end
	if fullDPS.causticGroundDPS > 0 then
		t_insert(fullDPS.skills, { name = "Best Caustic Ground DPS", dps = fullDPS.causticGroundDPS, count = 1, source = causticGroundSource })
		fullDPS.TotalDotDPS = fullDPS.TotalDotDPS + fullDPS.causticGroundDPS
	end
	if fullDPS.impaleDPS > 0 then
		t_insert(fullDPS.skills, { name = "Full Impale DPS", dps = fullDPS.impaleDPS, count = 1 })
		fullDPS.combinedDPS = fullDPS.combinedDPS + fullDPS.impaleDPS
	end
	if fullDPS.decayDPS > 0 then
		t_insert(fullDPS.skills, { name = "Full Decay DPS", dps = fullDPS.decayDPS, count = 1 })
		fullDPS.TotalDotDPS = fullDPS.TotalDotDPS + fullDPS.decayDPS
	end
	if fullDPS.dotDPS > 0 then
		t_insert(fullDPS.skills, { name = "Full DoT DPS", dps = fullDPS.dotDPS, count = 1 })
		fullDPS.TotalDotDPS = fullDPS.TotalDotDPS + fullDPS.dotDPS
	end
	fullDPS.TotalDotDPS = m_min(fullDPS.TotalDotDPS, data.misc.DotDpsCap)
	fullDPS.combinedDPS = fullDPS.combinedDPS + fullDPS.TotalDotDPS
	if fullDPS.cullingMulti > 0 then
		fullDPS.cullingDPS = fullDPS.combinedDPS * (fullDPS.cullingMulti - 1)
		t_insert(fullDPS.skills, { name = "Full Culling DPS", dps = fullDPS.cullingDPS, count = 1 })
		fullDPS.combinedDPS = fullDPS.combinedDPS + fullDPS.cullingDPS
	end

	return fullDPS
end

-- Process active skill; a trigger-source cost probe returns the partial output of a rejected candidate
function calcs.buildActiveSkill(env, mode, skill, targetUUID, limitedProcessingFlags, minimumCost, sourceCache)
	-- Only a rejected probe's environment can be reused: published results keep referencing theirs
	local reusable = sourceCache and sourceCache.rejectedEnv
	if reusable then
		sourceCache.rejectedEnv = nil
	end
	local fullEnv, cachedPlayerDB, cachedEnemyDB, cachedMinionDB = calcs.initEnv(env.build, mode, env.override, reusable)
	fullEnv.buildBreakdown = false
	fullEnv.triggerSourceCost = minimumCost

	-- env.limitedSkills contains a map of uuids that should be limited in calculation
	-- this is in order to prevent infinite recursion loops
	fullEnv.limitedSkills = fullEnv.limitedSkills or {}
	for uuid, _ in pairs(env.limitedSkills or {}) do
		fullEnv.limitedSkills[uuid] = true
	end
	for _, uuid in ipairs(limitedProcessingFlags or {}) do
		fullEnv.limitedSkills[uuid] = true
	end

	targetUUID = targetUUID or cacheSkillUUID(skill, env)
	for _, activeSkill in ipairs(fullEnv.player.activeSkillList) do
		local activeSkillUUID = cacheSkillUUID(activeSkill, fullEnv)
		if activeSkillUUID == targetUUID then
			fullEnv.player.mainSkill = activeSkill
			if calcs.perform(fullEnv, true) == false then
				if sourceCache and not fullEnv.minion and not activeSkill.mirage and not activeSkill.skillFlags.globalTrigger then
					sourceCache.rejectedEnv = { env = fullEnv, cachedPlayerDB = cachedPlayerDB, cachedEnemyDB = cachedEnemyDB, cachedMinionDB = cachedMinionDB, accelerate = { nodeAlloc = not (env.override.addNodes or env.override.removeNodes), requirementsItems = true, requirementsGems = true, skills = true } }
				end
				return fullEnv.player.output
			end
			return
		end
	end
	ConPrintf("[calcs.buildActiveSkill] Failed to process skill: " .. skill.activeEffect.grantedEffect.name)
end

-- Build output for display in the side bar or calcs tab
function calcs.buildOutput(build, mode)
	-- Default effects of non-damaging ailments left empty in the configuration, solved by CalcsTab:BuildOutput
	local defaults = build.ailmentDefaults
	local override = { ailmentDefaults = defaults }

	-- Build output for selected main skill
	local env, cachedPlayerDB, cachedEnemyDB, cachedMinionDB = calcs.initEnv(build, mode, override)
	calcs.perform(env)

	local output = env.player.output

	-- Build output across all skills added to FullDPS skills
	local fullDPS = calcs.calcFullDPS(build, "CALCULATOR", { ailmentDefaults = defaults }, { cachedPlayerDB = cachedPlayerDB, cachedEnemyDB = cachedEnemyDB, cachedMinionDB = cachedMinionDB, env = nil })

	-- Add Full DPS data to main `env`
	env.player.output.SkillDPS = fullDPS.skills
	env.player.output.FullDPS = fullDPS.combinedDPS
	env.player.output.FullDotDPS = fullDPS.TotalDotDPS

	if mode == "MAIN" then
		for _, skill in ipairs(env.player.activeSkillList) do
			local uuid = cacheSkillUUID(skill, env)
			if not GlobalCache.cachedData[mode][uuid] then
				calcs.buildActiveSkill(env, mode, skill, uuid)
			end
			if GlobalCache.cachedData[mode][uuid] then
				output.EnergyShieldProtectsMana = env.modDB:Flag(nil, "EnergyShieldProtectsMana")
				for pool, costResource in pairs({["LifeUnreserved"] = "LifeCost", ["ManaUnreserved"] = "ManaCost", ["Rage"] = "RageCost", ["EnergyShield"] = "ESCost"}) do
					local cachedCost = GlobalCache.cachedData[mode][uuid].Env.player.output[costResource]
					if cachedCost then
						local totalPool = (output.EnergyShieldProtectsMana and costResource == "ManaCost" and output["EnergyShield"] or 0) + (output[pool] or 0)
						if totalPool < cachedCost then
							local rawPool = pool:gsub("Unreserved$", "")
							local reservation = GlobalCache.cachedData[mode][uuid].Env.player.mainSkill and GlobalCache.cachedData[mode][uuid].Env.player.mainSkill.skillData[rawPool .. "ReservedPercent"]
							-- Skill has both cost and reservation check if there's available pool for raw cost before reservation
							if not reservation or (reservation and (totalPool + m_ceil((output[rawPool] or 0) * reservation / 100)) < cachedCost) then
								if env.player.mainSkill and env.player.mainSkill.activeEffect.grantedEffect.name == skill.activeEffect.grantedEffect.name then
									output[costResource.."Warning"] = true
								end
								output[costResource.."WarningList"] = output[costResource.."WarningList"] or {}
								t_insert(output[costResource.."WarningList"], skill.activeEffect.grantedEffect.name)
							end
						end
					end
				end
				for pool, costResource in pairs({["LifeUnreservedPercent"] = "LifePercentCost", ["ManaUnreservedPercent"] = "ManaPercentCost"}) do
					local cachedCost = GlobalCache.cachedData[mode][uuid].Env.player.output[costResource]
					if cachedCost then
						if (output[pool] or 0) < cachedCost then
							output[costResource.."PercentCostWarningList"] = output[costResource.."PercentCostWarningList"] or {}
							t_insert(output[costResource.."PercentCostWarningList"], skill.activeEffect.grantedEffect.name)
						end
					end
				end
			end
		end
	
		output.ExtraPoints = env.modDB:Sum("BASE", nil, "ExtraPoints")

		local specCfg = {
			source = "Tree"
		}
		output["Spec:LifeInc"] = env.modDB:Sum("INC", specCfg, "Life")
		output["Spec:ManaInc"] = env.modDB:Sum("INC", specCfg, "Mana")
		output["Spec:ArmourInc"] = env.modDB:Sum("INC", specCfg, "Armour", "ArmourAndEvasion")
		output["Spec:EvasionInc"] = env.modDB:Sum("INC", specCfg, "Evasion", "ArmourAndEvasion")
		output["Spec:EnergyShieldInc"] = env.modDB:Sum("INC", specCfg, "EnergyShield")

		env.skillsUsed = { }
		for _, activeSkill in ipairs(env.player.activeSkillList) do
			for _, skillEffect in ipairs(activeSkill.effectList) do
				env.skillsUsed[skillEffect.grantedEffect.name] = true
			end
			if activeSkill.minion then
				for	_, activeSkill in ipairs(activeSkill.minion.activeSkillList) do
					env.skillsUsed[activeSkill.activeEffect.grantedEffect.id] = true
				end
			end
		end

		env.conditionsUsed = { }
		env.enemyConditionsUsed = { }
		env.minionConditionsUsed = { }
		env.multipliersUsed = { }
		env.enemyMultipliersUsed = { }
		env.perStatsUsed = { }
		env.enemyPerStatsUsed = { }
		env.tagTypesUsed = { }
		env.modsUsed = { }
		local function addTo(out, var, mod)
			-- Do not count Base mods as mods being actually used as they are only used as descriptors for mods
			if mod.source == "Base" then
				return
			end
			if not out[var] then
				out[var] = { }
			end
			t_insert(out[var], mod)
		end
		local function addVarTag(out, tag, mod)
			if tag.varList then
				for _, var in ipairs(tag.varList) do
					addTo(out, var, mod)
				end
			else
				addTo(out, tag.var, mod)
			end
		end
		local function addStatTag(out, tag, mod)
			if tag.varList then
				for _, var in ipairs(tag.statList) do
					addTo(out, var, mod)
				end
			elseif tag.stat then
				addTo(out, tag.stat, mod)
			end
		end
		local function addModTags(actor, mod)
			addTo(env.modsUsed, mod.name, mod)
			
			-- Imply enemy conditionals based on damage type
			-- Needed to preemptively show config options for elemental ailments
			for dmgType, conditions in pairs({["[fi][ig][rn][ei]t?e?"] = {"Ignited", "Burning"}, ["[cf][or][le][de]z?e?"] = {"Frozen"}}) do
				if mod.name:lower():match(dmgType) then
					for _, var in ipairs(conditions) do
						addTo(env.enemyConditionsUsed, var, mod)
					end
				end
			end
			
			for _, tag in ipairs(mod) do
				addTo(env.tagTypesUsed, tag.type, mod)
				if tag.type == "IgnoreCond" then
					break
				elseif tag.type == "Condition" then
					if actor == env.player then
						addVarTag(env.conditionsUsed, tag, mod)
					else
						addVarTag(env.minionConditionsUsed, tag, mod)
					end
				elseif tag.type == "ActorCondition" and tag.var then
					if tag.actor == "enemy" then
						addTo(env.enemyConditionsUsed, tag.var, mod)
					else
						addTo(env.conditionsUsed, tag.var, mod)
					end
				elseif tag.type == "Multiplier" or tag.type == "MultiplierThreshold" then
					if not tag.actor then
						if actor == env.player then
							addVarTag(env.multipliersUsed, tag, mod)
						end
					elseif tag.actor == "enemy" then
						addVarTag(env.enemyMultipliersUsed, tag, mod)
					end
				elseif tag.type == "PerStat" or tag.type == "StatThreshold" then
					if not tag.actor then
						if actor == env.player then
							addStatTag(env.perStatsUsed, tag, mod)
						end
					elseif tag.actor == "enemy" then
						addStatTag(env.enemyPerStatsUsed, tag, mod)
					end
				end
			end
		end
		for _, actor in ipairs({env.player, env.minion}) do
			for modName, modList in pairs(actor.modDB.mods) do
				for _, mod in ipairs(modList) do
					addModTags(actor, mod)
				end
			end
		end
		for _, activeSkill in pairs(env.player.activeSkillList) do
			for _, mod in ipairs(activeSkill.baseSkillModList) do
				addModTags(env.player, mod)
			end
			for _, mod in ipairs(activeSkill.skillModList) do
				addTo(env.modsUsed, mod.name, mod)
				for _, tag in ipairs(mod) do
					addTo(env.tagTypesUsed, tag.type, mod)
				end
			end
			if activeSkill.minion then
				for _, activeSkill in pairs(activeSkill.minion.activeSkillList) do
					for _, mod in ipairs(activeSkill.baseSkillModList) do
						addModTags(env.minion, mod)
					end
				end
			end
		end
		for modName, modList in pairs(env.enemyDB.mods) do
			for _, mod in ipairs(modList) do
				for _, tag in ipairs(mod) do
					if tag.type == "IgnoreCond" then
						break
					elseif tag.type == "Condition" then
						addVarTag(env.enemyConditionsUsed, tag, mod)
					elseif tag.type == "ActorCondition" and tag.var then
						if tag.actor == "enemy" or tag.actor == "player" then
							addTo(env.conditionsUsed, tag.var, mod)
						else
							addTo(env.enemyConditionsUsed, tag.var, mod)
						end
					elseif tag.type == "Multiplier" or tag.type == "MultiplierThreshold" then
						if not tag.actor then
							addVarTag(env.enemyMultipliersUsed, tag, mod)
						end
					end
				end
			end
		end
--		ConPrintf("=== Cond ===")
--		ConPrintTable(env.conditionsUsed)
--		ConPrintf("=== Mult ===")
--		ConPrintTable(env.multipliersUsed)
--		ConPrintf("=== Minion Cond ===")
--		ConPrintTable(env.minionConditionsUsed)
--		ConPrintf("=== Enemy Cond ===")
--		ConPrintTable(env.enemyConditionsUsed)
--		ConPrintf("=== Enemy Mult ===")
--		ConPrintTable(env.enemyMultipliersUsed)
	elseif mode == "CALCS" then
		local buffList = { }
		local combatList = { }
		local curseList = { }
		if output.PowerCharges > 0 then
			t_insert(combatList, s_format("%d Power Charges", output.PowerCharges))
		end
		if output.AbsorptionCharges > 0 then
			t_insert(combatList, s_format("%d Absorption Charges", output.AbsorptionCharges))
		end
		if output.FrenzyCharges > 0 then
			t_insert(combatList, s_format("%d Frenzy Charges", output.FrenzyCharges))
		end
		if output.AfflictionCharges > 0 then
			t_insert(combatList, s_format("%d Affliction Charges", output.AfflictionCharges))
		end
		if output.EnduranceCharges > 0 then
			t_insert(combatList, s_format("%d Endurance Charges", output.EnduranceCharges))
		end
		if output.BrutalCharges > 0 then
			t_insert(combatList, s_format("%d Brutal Charges", output.BrutalCharges))
		end
		if output.BrineCharges > 0 then
			t_insert(combatList, s_format("%d Brine Charges", output.BrineCharges))
		end
		if output.SiphoningCharges > 0 then
			t_insert(combatList, s_format("%d Siphoning Charges", output.SiphoningCharges))
		end
		if output.ChallengerCharges > 0 then
			t_insert(combatList, s_format("%d Challenger Charges", output.ChallengerCharges))
		end
		if output.BlitzCharges > 0 then
			t_insert(combatList, s_format("%d Blitz Charges", output.BlitzCharges))
		end
		if build.calcsTab.mainEnv.multipliersUsed["InspirationCharge"] then
			t_insert(combatList, s_format("%d Inspiration Charges", output.InspirationCharges))
		end
		if output.GhostShrouds > 0 then
			t_insert(combatList, s_format("%d Ghost Shrouds", output.GhostShrouds))
		end
		if output.CrabBarriers > 0 then
			t_insert(combatList, s_format("%d Crab Barriers", output.CrabBarriers))
		end
		if build.calcsTab.mainEnv.multipliersUsed["BloodCharge"] then
			t_insert(combatList, s_format("%d Blood Charges", output.BloodCharges))
		end
		if build.calcsTab.mainEnv.multipliersUsed["SpiritCharge"] then
			t_insert(combatList, s_format("%d Spirit Charges", output.SpiritCharges))
		end
		if build.calcsTab.mainEnv.multipliersUsed["SpiritInfusion"] then
			t_insert(combatList, s_format("%d Spirit Infusions", output.SpiritInfusions))
		end
		if env.player.mainSkill.baseSkillModList:Flag(env.player.mainSkill.skillCfg, "Cruelty") then
			t_insert(combatList, "Cruelty")
		end
		if env.modDB:Flag(nil, "Fortify") then
			t_insert(combatList, "Fortify")
		end
		if env.modDB:Flag(nil, "Onslaught") then
			t_insert(combatList, "Onslaught")
		end
		if env.modDB:Flag(nil, "UnholyMight") then
			t_insert(combatList, "Unholy Might")
		end
		if env.modDB:Flag(nil, "ChaoticMight") then
			t_insert(combatList, "Chaotic Might")
		end
		if env.modDB:Flag(nil, "Tailwind") then
			t_insert(combatList, "Tailwind")
		end
		if env.modDB:Flag(nil, "Adrenaline") then
			t_insert(combatList, "Adrenaline")
		end
		if env.modDB:Flag(nil, "AlchemistsGenius") then
			t_insert(combatList, "Alchemist's Genius")
		end
		if env.modDB:Flag(nil, "HerEmbrace") then
			t_insert(combatList, "Her Embrace")
		end
		if env.modDB:Flag(nil, "AccelerationShrine") then
			t_insert(combatList, "Acceleration Shrine")
		end
		if env.modDB:Flag(nil, "BrutalShrine") then
			t_insert(combatList, "Brutal Shrine")
		end
		if env.modDB:Flag(nil, "DiamondShrine") then
			t_insert(combatList, "Diamond Shrine")
		end
		if env.modDB:Flag(nil, "DivineShrine") then
			t_insert(combatList, "Divine Shrine")
		end
		if env.modDB:Flag(nil, "EchoingShrine") then
			t_insert(combatList, "Echoing Shrine")
		end
		if env.modDB:Flag(nil, "GloomShrine") then
			t_insert(combatList, "Gloom Shrine")
		end
		if env.modDB:Flag(nil, "GreaterFreezingShrine") then
			t_insert(combatList, "Greater Freezing Shrine")
		end
		if env.modDB:Flag(nil, "GreaterShockingShrine") then
			t_insert(combatList, "Greater Shocking Shrine")
		end
		if env.modDB:Flag(nil, "GreaterSkeletalShrine") then
			t_insert(combatList, "Greater Skeletal Shrine")
		end
		if env.modDB:Flag(nil, "ImpenetrableShrine") then
			t_insert(combatList, "Impenetrable Shrine")
		end
		if env.modDB:Flag(nil, "MassiveShrine") then
			t_insert(combatList, "Massive Shrine")
		end
		if env.modDB:Flag(nil, "ReplenishingShrine") then
			t_insert(combatList, "Replenishing Shrine")
		end
		if env.modDB:Flag(nil, "ResistanceShrine") then
			t_insert(combatList, "Resistance Shrine")
		end
		if env.modDB:Flag(nil, "ResonatingShrine") then
			t_insert(combatList, "Resonating Shrine")
		end
		if env.modDB:Flag(nil, "LesserAccelerationShrine") then
			t_insert(combatList, "Lesser Acceleration Shrine")
		end
		if env.modDB:Flag(nil, "LesserBrutalShrine") then
			t_insert(combatList, "Lesser Brutal Shrine")
		end
		if env.modDB:Flag(nil, "LesserImpenetrableShrine") then
			t_insert(combatList, "Lesser Impenetrable Shrine")
		end
		if env.modDB:Flag(nil, "LesserMassiveShrine") then
			t_insert(combatList, "Lesser Massive Shrine")
		end
		if env.modDB:Flag(nil, "LesserReplenishingShrine") then
			t_insert(combatList, "Lesser Replenishing Shrine")
		end
		if env.modDB:Flag(nil, "LesserResistanceShrine") then
			t_insert(combatList, "Lesser Resistance Shrine")
		end
		if env.modDB:Flag(nil, "BloodShrineOfRats") then
			t_insert(combatList, "Blood Shrine of Rats")
		end
		if env.modDB:Flag(nil, "BloodShrineOfLocusts") then
			t_insert(combatList, "Blood Shrine of Locusts")
		end
		if env.modDB:Flag(nil, "BloodShrineOfToads") then
			t_insert(combatList, "Blood Shrine of Toads")
		end
		if env.modDB:Flag(nil, "BloodShrineOfCrows") then
			t_insert(combatList, "Blood Shrine of Crows")
		end
		if env.modDB:Flag(nil, "BloodShrineOfBats") then
			t_insert(combatList, "Blood Shrine of Bats")
		end
		for name in pairs(env.buffs) do
			t_insert(buffList, name)
		end
		if env.modDB:Flag(nil, "Elusive") then
			t_insert(combatList, "Elusive")
		end
		table.sort(buffList)
		env.player.breakdown.SkillBuffs = { modList = { } }
		for _, name in ipairs(buffList) do
			for _, mod in ipairs(env.buffs[name]) do
				local value = env.modDB:EvalMod(mod)
				if value and value ~= 0 then
					t_insert(env.player.breakdown.SkillBuffs.modList, {
						mod = mod,
						value = value,
					})
				end
			end
		end
		env.player.breakdown.SkillDebuffs = { modList = { } }
		for name, modList in pairs(env.debuffs) do
			t_insert(curseList, name)
		end
		table.sort(curseList)
		for index, name in ipairs(curseList) do
			for _, mod in ipairs(env.debuffs[name]) do
				local value = env.enemy.modDB:EvalMod(mod)
				if value and value ~= 0 then
					t_insert(env.player.breakdown.SkillDebuffs.modList, {
						mod = mod,
						value = value,
					})
				end
			end
			local stackCount = env.debuffs[name]:Sum("BASE", nil, "Multiplier:"..name.."Stack")
			if stackCount > 0 then
				curseList[index] = name .. " (" .. stackCount .. " stack" .. (stackCount > 1 and "s" or "") .. ")"
			end
		end
		for _, slot in ipairs(env.curseSlots) do
			t_insert(curseList, slot.name)
			if slot.modList then
				for _, mod in ipairs(slot.modList) do
					local value = env.enemy.modDB:EvalMod(mod)
					if value and value ~= 0 then
						t_insert(env.player.breakdown.SkillDebuffs.modList, {
							mod = mod,
							value = value,
						})
					end
				end
			end
		end
		output.BuffList = table.concat(buffList, ", ")
		output.CombatList = table.concat(combatList, ", ")
		output.CurseList = table.concat(curseList, ", ")
		if env.minion then
			local buffList = { }
			local combatList = { }
			if output.Minion.PowerCharges > 0 then
				t_insert(combatList, s_format("%d Power Charges", output.Minion.PowerCharges))
			end
			if output.Minion.FrenzyCharges > 0 then
				t_insert(combatList, s_format("%d Frenzy Charges", output.Minion.FrenzyCharges))
			end
			if output.Minion.EnduranceCharges > 0 then
				t_insert(combatList, s_format("%d Endurance Charges", output.Minion.EnduranceCharges))
			end
			if env.minion.modDB:Flag(nil, "Fortify") then
				t_insert(combatList, "Fortify")
			end
			if env.minion.modDB:Flag(nil, "Onslaught") then
				t_insert(combatList, "Onslaught")
			end
			if env.minion.modDB:Flag(nil, "UnholyMight") then
				t_insert(combatList, "Unholy Might")
			end
			if env.minion.modDB:Flag(nil, "ChaoticMight") then
				t_insert(combatList, "Chaotic Might")
			end
			if env.minion.modDB:Flag(nil, "Tailwind") then
				t_insert(combatList, "Tailwind")
			end
			if env.minion.modDB:Flag(nil, "DiamondShrine") then
				t_insert(combatList, "Diamond Shrine")
			end
			if env.minion.modDB:Flag(nil, "MassiveShrine") then
				t_insert(combatList, "Massive Shrine")
			end
			for name in pairs(env.minionBuffs) do
				t_insert(buffList, name)
			end
			table.sort(buffList)
			env.minion.breakdown.SkillBuffs = { modList = { } }
			for _, name in ipairs(buffList) do
				for _, mod in ipairs(env.minionBuffs[name]) do
					local value = env.minion.modDB:EvalMod(mod)
					if value and value ~= 0 then
						t_insert(env.minion.breakdown.SkillBuffs.modList, {
							mod = mod,
							value = value,
						})
					end
				end
			end
			env.minion.breakdown.SkillDebuffs = env.player.breakdown.SkillDebuffs
			output.Minion.BuffList = table.concat(buffList, ", ")
			output.Minion.CombatList = table.concat(combatList, ", ")
			output.Minion.CurseList = output.CurseList
		end

		-- infoDump(env)
	end

	return env
end

return calcs
