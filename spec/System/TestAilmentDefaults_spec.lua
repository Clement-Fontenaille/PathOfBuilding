describe("Default effect of non-damaging ailments", function()
	before_each(function()
		newBuild()
		build.skillsTab:PasteSocketGroup("Slot: Weapon 1\nArc 20/0  1\n")
		build.configTab.input.enemyIsBoss = "None"
		build.configTab.input.customMods = "Adds 1000 to 3000 Lightning Damage to Spells\n50% chance to Shock"
		build.configTab.input.conditionEnemyShocked = true
	end)

	local function rebuild()
		build.configTab:BuildModList()
		runCallback("OnFrame")
	end

	it("uses the solved average Shock when the effect is left empty", function()
		rebuild()
		local output = build.calcsTab.mainOutput
		assert.is_true(output.CurrentShock > 0)
		assert.are.equals(output.CurrentShock, build.ailmentDefaults.conditionShockEffect)
	end)

	it("solves a fixed point: the Shock it applies is the Shock it inflicts", function()
		rebuild()
		local output = build.calcsTab.mainOutput
		local maximum = output.MaximumShock
		if output.CurrentShock < maximum then
			assert.is_true(math.abs(output.ShockEffectiveAverage - output.CurrentShock) <= 0.5)
		else
			assert.is_true(output.ShockEffectiveAverage >= maximum - 0.5)
		end
	end)

	it("shows the solved value as a placeholder", function()
		rebuild()
		local control = build.configTab.varControls.conditionShockEffect
		assert.is_true(math.abs(tonumber(control.placeholder) - build.calcsTab.mainOutput.CurrentShock) < 0.005)
	end)

	it("labels the predicted effect, the average hit and the average crit in the Calcs tab breakdown", function()
		rebuild()
		local breakdown = build.calcsTab.calcsEnv.player.breakdown.ShockDPS
		local labels = { }
		for _, row in ipairs(breakdown.rowList) do
			labels[#labels + 1] = row.effect
		end
		labels = table.concat(labels, "\n")
		assert.is_true(labels:find("current, predicted", 1, true) ~= nil)
		assert.is_true(labels:find("hit", 1, true) ~= nil)
		assert.is_true(labels:find("crit", 1, true) ~= nil)
		assert.is_true(breakdown.footer:find("predicted:", 1, true) ~= nil)
	end)

	it("keeps an entered value", function()
		build.configTab.input.conditionShockEffect = 7
		rebuild()
		assert.are.equals(7, build.calcsTab.mainOutput.CurrentShock)
		assert.is_nil(build.ailmentDefaults)
	end)

	it("does nothing when the enemy is not set as Shocked", function()
		build.configTab.input.conditionEnemyShocked = false
		rebuild()
		assert.are.equals(0, build.calcsTab.mainOutput.CurrentShock or 0)
		assert.is_nil(build.ailmentDefaults)
	end)

	it("gives comparisons the same equilibrium as the sidebar", function()
		rebuild()
		local calcFunc, baseOutput = build.calcsTab:GetMiscCalculator()
		assert.are.equals(build.calcsTab.mainOutput.CurrentShock, baseOutput.CurrentShock)
		local unchanged = calcFunc({ conditions = { } })
		assert.are.equals(baseOutput.CurrentShock, unchanged.CurrentShock)
	end)
end)

describe("Default effect of non-damaging ailments with permanent sources and minimums", function()
	-- Hits too small to Shock a Pinnacle boss on their own, and rarely Shocking
	local baseMods = "Adds 1000 to 3000 Lightning Damage to Spells\n5% chance to Shock"
	local minimumMod = "Shocks from your Hits always increase Damage taken by at least 20%"

	before_each(function()
		newBuild()
		build.skillsTab:PasteSocketGroup("Slot: Weapon 1\nArc 20/0  1\n")
		build.configTab.input.enemyIsBoss = "Pinnacle"
		build.configTab.input.customMods = baseMods
		build.configTab.input.conditionEnemyShocked = true
	end)

	local function rebuild()
		build.configTab:BuildModList()
		runCallback("OnFrame")
	end

	local function addSkitterbots()
		build.skillsTab:PasteSocketGroup("Summon Skitterbots 20/0  1\n")
		build.mainSocketGroup = 1
	end

	it("keeps the enemy at least at the effect of permanent sources", function()
		addSkitterbots()
		rebuild()
		local output = build.calcsTab.mainOutput
		assert.is_true(output.ShockPermanentEffect > 0)
		assert.is_true(output.ShockEffectiveAverage >= output.ShockPermanentEffect)
		assert.are.equals(build.ailmentDefaults.conditionShockEffect, output.CurrentShock)
	end)

	it("averages hits over permanent sources instead of keeping the larger of the two", function()
		addSkitterbots()
		build.configTab.input.customMods = baseMods.."\n"..minimumMod
		rebuild()
		local output = build.calcsTab.mainOutput
		local perHit = 20 * output.ShockEffectMod
		assert.is_true(output.ShockPermanentEffect < perHit)
		assert.is_true(output.ShockEffectiveAverage > output.ShockPermanentEffect)
		assert.is_true(output.ShockEffectiveAverage < perHit)
	end)

	it("applies the minimum of your hits to the hits that Shock, not permanently", function()
		build.configTab.input.customMods = baseMods.."\n"..minimumMod
		rebuild()
		local output = build.calcsTab.mainOutput
		assert.is_true(output.ShockEffectiveUptime < 1)
		assert.is_true(output.CurrentShock > 0)
		assert.is_true(output.CurrentShock < 20 * output.ShockEffectMod)
	end)

	it("scales the minimum of your hits by the skill's own effect modifiers", function()
		build.skillsTab:PasteSocketGroup("Arc 20/0  1\nUnbound Ailments 20/0  1\n")
		build.mainSocketGroup = 2
		build.configTab.input.customMods = baseMods.."\n"..minimumMod
		rebuild()
		local output = build.calcsTab.mainOutput
		assert.is_true(output.ShockEffectMod > 1)
		-- Each Shocking hit inflicts the minimum scaled by its effect modifier, rounded down as the game does
		local expected = output.ShockEffectiveUptime * math.floor(20 * output.ShockEffectMod)
		assert.is_true(math.abs(output.ShockEffectiveAverage - expected) <= 0.01 * expected)
	end)
end)

describe("Default effects of coupled non-damaging ailments", function()
	local function rebuild()
		build.configTab:BuildModList()
		runCallback("OnFrame")
	end

	local function setup(gems, mods, checks)
		newBuild()
		build.skillsTab:PasteSocketGroup("Slot: Weapon 1\n"..gems)
		build.configTab.input.enemyIsBoss = "Pinnacle"
		build.configTab.input.customMods = mods
		for _, check in ipairs(checks) do
			build.configTab.input[check] = true
		end
		rebuild()
	end

	-- Every predicted effect is the effect it inflicts once all of them are applied
	local function assertSettled(ailments)
		local output = build.calcsTab.mainOutput
		assert.is_falsy(build.ailmentDefaultsUnsettled)
		for _, ailment in ipairs(ailments) do
			assert.is_true(output["Current"..ailment] > 0)
			assert.is_true(math.abs(output[ailment.."EffectiveAverage"] - output["Current"..ailment]) < 0.02)
		end
	end

	it("settles a Chill that raises the Shock (Bonechill)", function()
		setup("Arc 20/0  1\nBonechill 20/0  1\n",
			"Adds 100000 to 300000 Cold Damage to Spells\nAdds 50000 to 150000 Lightning Damage to Spells\nYour Cold Damage can Shock\n20% chance to Shock\n20% chance to Chill",
			{ "conditionEnemyShocked", "conditionEnemyChilled" })
		assertSettled({ "Shock", "Chill" })
		local coupled = build.calcsTab.mainOutput.CurrentShock
		build.configTab.input.conditionEnemyChilled = false
		rebuild()
		assert.is_true(coupled > build.calcsTab.mainOutput.CurrentShock)
	end)

	it("settles a Scorch that lowers the Shock (Invert the Rules)", function()
		setup("Arc 20/0  1\nInvert the Rules 20/0  1\n",
			"Adds 100000 to 300000 Fire Damage to Spells\nAdds 100000 to 300000 Lightning Damage to Spells\n30% chance to Scorch Enemies\n20% chance to Shock",
			{ "conditionEnemyShocked", "conditionEnemyScorched" })
		assertSettled({ "Shock", "Scorch" })
		local coupled = build.calcsTab.mainOutput.CurrentShock
		build.configTab.input.conditionEnemyScorched = false
		rebuild()
		assert.is_true(coupled < build.calcsTab.mainOutput.CurrentShock)
	end)
end)
