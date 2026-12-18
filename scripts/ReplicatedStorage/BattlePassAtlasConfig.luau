--[[
	BattlePassAtlasConfig.luau (ReplicatedStorage > ModuleScript)
	Точная карта спрайтов большого новогоднего UI-атласа (1024×1024 RGBA, 6 рядов).
	Изображение загружено с прозрачным фоном, все координаты измерены по альфа-каналу.
]]

local BattlePassAtlasConfig = {}

-- =========================================================================
-- 👇 ID ЗАГРУЖЕННОГО НОВОГОДНЕГО UI-АТЛАСА (1024×1024 RGBA)
-- Если когда-либо захочешь заменить картинку — поменяй только эту строку.
-- При пустом значении или "rbxassetid://0" UI безопасно откатится на базовый стиль
-- без единой ошибки "Request asset was not found" в Output.
-- =========================================================================
BattlePassAtlasConfig.BATTLE_PASS_ATLAS_ID = "rbxassetid://124429212853954"
BattlePassAtlasConfig.ATLAS_SIZE = Vector2.new(1024, 1024)

-- Карта координат (ImageRectOffset + ImageRectSize) для исходного 1024×1024 PNG
BattlePassAtlasConfig.RECTS = {
	-- Ряд 1: шапки и ледяные ленты
	IceHeader           = { Offset = Vector2.new(16, 27),   Size = Vector2.new(309, 163) },
	GoldHeader          = { Offset = Vector2.new(352, 26),  Size = Vector2.new(319, 166) },
	IceRibbonTop        = { Offset = Vector2.new(705, 27),  Size = Vector2.new(298, 84)  },
	IceRibbonBottom     = { Offset = Vector2.new(706, 114), Size = Vector2.new(296, 76)  },

	-- Ряд 2: вертикальные и квадратные рамки карточек
	IceCardFrame        = { Offset = Vector2.new(58, 227),  Size = Vector2.new(140, 182) },
	GoldCardFrame       = { Offset = Vector2.new(313, 223), Size = Vector2.new(142, 188) },
	LockedIceCard       = { Offset = Vector2.new(531, 229), Size = Vector2.new(132, 184) },
	IceSquareFrame      = { Offset = Vector2.new(698, 247), Size = Vector2.new(140, 141) },
	GoldSquareFrame     = { Offset = Vector2.new(869, 245), Size = Vector2.new(139, 145) },

	-- Ряд 3: кнопки и значки
	GreenGiftButton     = { Offset = Vector2.new(21, 452),  Size = Vector2.new(213, 84)  },
	GoldWingButton      = { Offset = Vector2.new(272, 442), Size = Vector2.new(224, 103) },
	IceLockBadge        = { Offset = Vector2.new(542, 437), Size = Vector2.new(111, 113) },
	SnowflakeBadge      = { Offset = Vector2.new(712, 437), Size = Vector2.new(112, 114) },
	GoldStarBadge       = { Offset = Vector2.new(877, 438), Size = Vector2.new(123, 111) },

	-- Ряд 4: монеты, звёзды и мини-эмблемы
	SnowflakeCoin       = { Offset = Vector2.new(34, 582),  Size = Vector2.new(103, 105) },
	StarCoin            = { Offset = Vector2.new(197, 576), Size = Vector2.new(119, 118) },
	DoubleStars         = { Offset = Vector2.new(365, 582), Size = Vector2.new(120, 107) },
	WingedStarCrest     = { Offset = Vector2.new(530, 582), Size = Vector2.new(135, 106) },
	MiniLaurelStar      = { Offset = Vector2.new(696, 595), Size = Vector2.new(97, 87)   },
	MiniSnowflake       = { Offset = Vector2.new(803, 582), Size = Vector2.new(95, 105)  },
	MiniWingStar        = { Offset = Vector2.new(909, 591), Size = Vector2.new(102, 88)  },

	-- Ряд 5: кольца свечения, большая снежинка, вспышки и блики
	CyanGlowRing        = { Offset = Vector2.new(11, 713),  Size = Vector2.new(148, 147) },
	GoldGlowRing        = { Offset = Vector2.new(182, 712), Size = Vector2.new(149, 148) },
	BigSnowflake        = { Offset = Vector2.new(355, 715), Size = Vector2.new(138, 144) },
	GoldBurst           = { Offset = Vector2.new(529, 717), Size = Vector2.new(137, 138) },
	WarmFlare           = { Offset = Vector2.new(710, 727), Size = Vector2.new(115, 117) },
	WhiteSparkleCluster = { Offset = Vector2.new(874, 722), Size = Vector2.new(128, 125) },

	-- Ряд 6: ленты, банты, морозные уголки, пыль и 4-лучевые звёзды
	RedBanner           = { Offset = Vector2.new(14, 890),  Size = Vector2.new(143, 49)  },
	GoldBanner          = { Offset = Vector2.new(14, 955),  Size = Vector2.new(143, 45)  },
	RedBowTL            = { Offset = Vector2.new(183, 881), Size = Vector2.new(88, 88)   },
	RedBowCorner        = { Offset = Vector2.new(183, 881), Size = Vector2.new(146, 131) },
	GoldBow             = { Offset = Vector2.new(354, 881), Size = Vector2.new(94, 93)   },
	IceCornerTL         = { Offset = Vector2.new(526, 883), Size = Vector2.new(79, 75)   },
	IceCornerBR         = { Offset = Vector2.new(592, 940), Size = Vector2.new(74, 68)   },
	GoldDust            = { Offset = Vector2.new(712, 889), Size = Vector2.new(111, 113) },
	FourPointStars      = { Offset = Vector2.new(883, 893), Size = Vector2.new(112, 102) },
}

-- Безопасная проверка валидности ID (защита от Request asset was not found)
function BattlePassAtlasConfig.IsValid()
	local id = tostring(BattlePassAtlasConfig.BATTLE_PASS_ATLAS_ID or "")
	return string.match(id, "^rbxassetid://%d+$") ~= nil and id ~= "rbxassetid://0"
end

-- Применяет спрайт к существующему ImageLabel / ImageButton
function BattlePassAtlasConfig.Apply(imageObj, key, scaleType)
	if not imageObj or not BattlePassAtlasConfig.IsValid() then return false end
	local rect = BattlePassAtlasConfig.RECTS[key]
	if not rect then return false end
	imageObj.Image = BattlePassAtlasConfig.BATTLE_PASS_ATLAS_ID
	imageObj.ImageRectOffset = rect.Offset
	imageObj.ImageRectSize = rect.Size
	if scaleType then
		imageObj.ScaleType = scaleType
	end
	return true
end

-- Удобный конструктор ImageLabel с точным спрайтом из атласа
function BattlePassAtlasConfig.CreateImage(parent, key, props)
	local rect = BattlePassAtlasConfig.RECTS[key]
	if not BattlePassAtlasConfig.IsValid() or not rect then
		return nil
	end
	local img = Instance.new("ImageLabel")
	img.Name = "Atlas_" .. tostring(key)
	img.BackgroundTransparency = 1
	img.BorderSizePixel = 0
	img.Active = false
	img.Image = BattlePassAtlasConfig.BATTLE_PASS_ATLAS_ID
	img.ImageRectOffset = rect.Offset
	img.ImageRectSize = rect.Size
	img.ScaleType = Enum.ScaleType.Fit
	if typeof(props) == "table" then
		for prop, val in pairs(props) do
			img[prop] = val
		end
	end
	img.Parent = parent
	return img
end

-- Возвращает ключ иконки награды по типу
function BattlePassAtlasConfig.GetRewardIconKey(rewardSpec, track)
	if not rewardSpec then return "GoldStarBadge" end
	local t = rewardSpec.Type
	if t == "Money" then return "SnowflakeCoin" end
	if t == "Crystals" then return (track == "Paid") and "StarCoin" or "MiniSnowflake" end
	if t == "LuckBoost" then return (track == "Paid") and "WingedStarCrest" or "MiniWingStar" end
	if t == "MutationBoost" then return "BigSnowflake" end
	if t == "Bundle" then return (track == "Paid") and "GoldStarBadge" or "MiniLaurelStar" end
	return "GoldStarBadge"
end

return BattlePassAtlasConfig
