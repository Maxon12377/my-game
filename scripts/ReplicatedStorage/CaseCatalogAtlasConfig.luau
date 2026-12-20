-- @AI-SCRIPT path=ReplicatedStorage/CaseCatalogAtlasConfig class=ModuleScript
--[[
	CaseCatalogAtlasConfig.luau (ReplicatedStorage > ModuleScript)
	Единый конфиг спрайт-атласа окна «Каталог кейсов» (CaseClient).

	Атлас: 1024x1024 RGBA, сетка 4x4, ячейка 256x256.
	Col/Row ниже — 0-based (Col 0 = левый столбец, Row 0 = верхний ряд),
	Offset/Size — точный кроп по альфа-каналу внутри ячейки (+2px запас),
	замерено по исходному PNG атласа. Менять ID/координаты только здесь —
	CaseClient берёт всё из этого модуля и без него безопасно работает
	на старом градиентном визуале.

	Применение по типам (важно для пропорций):
	  • Fit    — кристаллы, золото, подарок, таймер, искра, закрытие,
	             подиумы (Fit + UIAspectRatioConstraint сохраняет пропорции);
	  • Stretch— только плашка скидки под её фиксированным размером 46x16;
	  • Slice  — рамка карточки: углы и бортик не искажаются
	             (SliceCenter задаётся в координатах кропа спрайта,
	             как в Roblox CoreScripts для спрайтов из атласов).
	Кнопки цены спрайтами Button* НЕ рисуем специально: родное соотношение
	211x95 при ширине плашки до ~300px растягивалось бы в разы. В CaseClient
	фон кнопки — чистый Frame + UIGradient + UIStroke (как до атласа),
	из атласа в кнопке только иконка валюты. Button* и GetButtonKey ниже
	лежат в конфиге про запас, если кнопки когда-нибудь перерисуем в 9-slice.
]]

local CaseCatalogAtlasConfig = {}

-- =========================================================================
-- 👇 ID ЗАГРУЖЕННОГО АТЛАСА КАТАЛОГА (1024x1024 RGBA, сетка 4x4)
-- Если когда-либо захочешь заменить картинку — поменяй только эту строку
-- (при одинаковой сетке 4x4 и разрешении 1024 координаты ниже подойдут).
-- При пустом значении или "rbxassetid://0" CaseClient откатится на
-- базовый градиентный стиль без единой ошибки "Request asset was not found".
-- =========================================================================
CaseCatalogAtlasConfig.CASE_CATALOG_ATLAS_ID = "rbxassetid://75064288689216"
CaseCatalogAtlasConfig.ATLAS_SIZE = Vector2.new(1024, 1024)
CaseCatalogAtlasConfig.GRID_COLS = 4
CaseCatalogAtlasConfig.GRID_ROWS = 4
CaseCatalogAtlasConfig.CELL_SIZE = 256

-- Карта координат: Col/Row (0-based) + ImageRectOffset + ImageRectSize.
-- SliceInset — отступ центра 9-slice от краёв кропа (только где нужен Slice).
CaseCatalogAtlasConfig.RECTS = {
	-- Ряд 1 (Row=0): валюты и бейджи
	CrystalBlue   = { Col = 0, Row = 0, Offset = Vector2.new(33, 27),   Size = Vector2.new(191, 214) },
	CrystalPurple = { Col = 1, Row = 0, Offset = Vector2.new(288, 27),  Size = Vector2.new(193, 212) },
	GoldBars      = { Col = 2, Row = 0, Offset = Vector2.new(535, 35),  Size = Vector2.new(211, 204) },
	DiscountTag   = { Col = 3, Row = 0, Offset = Vector2.new(794, 35),  Size = Vector2.new(198, 202) },

	-- Ряд 2 (Row=1): кнопки-плашки (заготовки капсул)
	ButtonBlue   = { Col = 0, Row = 1, Offset = Vector2.new(23, 337),  Size = Vector2.new(211, 95), SliceInset = 36 },
	ButtonPurple = { Col = 1, Row = 1, Offset = Vector2.new(279, 337), Size = Vector2.new(211, 95), SliceInset = 36 },
	ButtonGold   = { Col = 2, Row = 1, Offset = Vector2.new(534, 337), Size = Vector2.new(212, 95), SliceInset = 36 },
	ButtonGreen  = { Col = 3, Row = 1, Offset = Vector2.new(790, 337), Size = Vector2.new(211, 95), SliceInset = 36 },

	-- Ряд 3 (Row=2): рамка карточки и подиумы под кейсы
	CardFrame    = { Col = 0, Row = 2, Offset = Vector2.new(41, 535),  Size = Vector2.new(174, 211), SliceInset = 28 },
	PodiumBlue   = { Col = 1, Row = 2, Offset = Vector2.new(273, 566), Size = Vector2.new(223, 180) },
	PodiumPurple = { Col = 2, Row = 2, Offset = Vector2.new(528, 568), Size = Vector2.new(224, 178) },
	PodiumGreen  = { Col = 3, Row = 2, Offset = Vector2.new(784, 566), Size = Vector2.new(224, 180) },

	-- Ряд 4 (Row=3): служебные иконки статусов и закрытия
	Gift        = { Col = 0, Row = 3, Offset = Vector2.new(26, 803),   Size = Vector2.new(200, 185) },
	Timer       = { Col = 1, Row = 3, Offset = Vector2.new(303, 816),  Size = Vector2.new(162, 162) },
	Spark       = { Col = 2, Row = 3, Offset = Vector2.new(548, 803),  Size = Vector2.new(184, 188) },
	CloseButton = { Col = 3, Row = 3, Offset = Vector2.new(820, 821),  Size = Vector2.new(151, 152) },
}

-- Безопасная проверка валидности ID (защита от Request asset was not found)
function CaseCatalogAtlasConfig.IsValid()
	local id = tostring(CaseCatalogAtlasConfig.CASE_CATALOG_ATLAS_ID or "")
	return string.match(id, "^rbxassetid://%d+$") ~= nil and id ~= "rbxassetid://0"
end

-- Ближайший цвет-кандидат к акценту кейса (акцент уже посчитан в CaseClient,
-- здесь только выбираем спрайт в цвет темы карточки).
local function nearestKey(accent, candidates)
	if typeof(accent) ~= "Color3" then return candidates[1].Key end
	local ar, ag, ab = accent.R * 255, accent.G * 255, accent.B * 255
	local bestKey, bestDist = candidates[1].Key, math.huge
	for _, c in ipairs(candidates) do
		local dr, dg, db = ar - c.R, ag - c.G, ab - c.B
		local dist = dr * dr + dg * dg + db * db
		if dist < bestDist then
			bestKey, bestDist = c.Key, dist
		end
	end
	return bestKey
end

local BUTTON_CANDIDATES = {
	{ Key = "ButtonBlue",   R = 95,  G = 215, B = 255 },
	{ Key = "ButtonPurple", R = 165, G = 115, B = 255 },
	{ Key = "ButtonGold",   R = 255, G = 210, B = 75  },
	{ Key = "ButtonGreen",  R = 69,  G = 222, B = 124 },
}

local PODIUM_CANDIDATES = {
	{ Key = "PodiumBlue",   R = 95,  G = 215, B = 255 },
	{ Key = "PodiumPurple", R = 165, G = 115, B = 255 },
	{ Key = "PodiumGreen",  R = 69,  G = 222, B = 124 },
}

local CRYSTAL_CANDIDATES = {
	{ Key = "CrystalBlue",   R = 95,  G = 215, B = 255 },
	{ Key = "CrystalPurple", R = 165, G = 115, B = 255 },
}

-- Кнопка цены: бесплатные — всегда зелёная, остальные — в цвет акцента кейса.
function CaseCatalogAtlasConfig.GetButtonKey(currency, accent)
	if currency == "Free" then return "ButtonGreen" end
	return nearestKey(accent, BUTTON_CANDIDATES)
end

-- Подиум под кейс — в цвет акцента (бесплатные акцентно-зелёные -> PodiumGreen).
function CaseCatalogAtlasConfig.GetPodiumKey(accent)
	return nearestKey(accent, PODIUM_CANDIDATES)
end

-- Иконка валюты в кнопке цены.
-- Бесплатные стартуют с Gift (CaseClient меняет на Timer, пока идёт кулдаун).
function CaseCatalogAtlasConfig.GetCurrencyIconKey(currency, accent)
	if currency == "Free" then return "Gift" end
	if currency == "Crystals" then return nearestKey(accent, CRYSTAL_CANDIDATES) end
	return "GoldBars"
end

local function applySliceCenter(imageObj, rect)
	if imageObj.ScaleType == Enum.ScaleType.Slice and rect.SliceInset then
		local inset = rect.SliceInset
		imageObj.SliceCenter = Rect.new(inset, inset, rect.Size.X - inset, rect.Size.Y - inset)
	end
end

-- Применяет спрайт к существующему ImageLabel / ImageButton
function CaseCatalogAtlasConfig.Apply(imageObj, key, scaleType)
	if not imageObj or not CaseCatalogAtlasConfig.IsValid() then return false end
	if not (imageObj:IsA("ImageLabel") or imageObj:IsA("ImageButton")) then return false end
	local rect = CaseCatalogAtlasConfig.RECTS[key]
	if not rect then return false end
	imageObj.Image = CaseCatalogAtlasConfig.CASE_CATALOG_ATLAS_ID
	imageObj.ImageRectOffset = rect.Offset
	imageObj.ImageRectSize = rect.Size
	if scaleType then
		imageObj.ScaleType = scaleType
	end
	applySliceCenter(imageObj, rect)
	return true
end

-- Удобный конструктор ImageLabel с точным спрайтом из атласа
function CaseCatalogAtlasConfig.CreateImage(parent, key, props)
	local rect = CaseCatalogAtlasConfig.RECTS[key]
	if not CaseCatalogAtlasConfig.IsValid() or not rect then
		return nil
	end
	local img = Instance.new("ImageLabel")
	img.Name = "CatalogAtlas_" .. tostring(key)
	img.BackgroundTransparency = 1
	img.BorderSizePixel = 0
	img.Active = false
	img.Image = CaseCatalogAtlasConfig.CASE_CATALOG_ATLAS_ID
	img.ImageRectOffset = rect.Offset
	img.ImageRectSize = rect.Size
	img.ScaleType = Enum.ScaleType.Fit
	if typeof(props) == "table" then
		for prop, val in pairs(props) do
			img[prop] = val
		end
	end
	applySliceCenter(img, rect)
	img.Parent = parent
	return img
end

return CaseCatalogAtlasConfig
-- @AI-END
