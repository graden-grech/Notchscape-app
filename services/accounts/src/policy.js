export const portableBooleans = new Set([
  "showDockIcon", "menubarIcon", "extendHoverArea", "openLastTabByDefault",
  "showOnLockScreen", "hideFromScreenRecording", "showEmojis", "alwaysShowTabs",
  "showMirror", "systemDashboardEnabled", "settingsIconInNotch", "lightingEffect",
  "enableShadow", "cornerRadiusScaling", "themeDetailsEnabled", "showNotHumanFace",
  "enableGestures", "closeGestureEnabled", "enableSneakPeek", "enableLyrics",
  "showPowerStatusNotifications", "batteryAlert20", "batteryAlert10", "batteryAlertFull",
  "batteryHistoryEnabled", "enableDownloadListener", "enableSafariDownloads", "hudReplacement",
  "inlineHUD", "enableGradient", "systemEventIndicatorShadow", "systemEventIndicatorUseAccent",
  "showOpenNotchHUD", "showOpenNotchHUDPercentage", "showClosedNotchHUDPercentage", "boringShelf",
  "openShelfByDefault", "shelfTapToOpen", "copyOnDrag", "autoRemoveShelfItems",
  "expandedDragDetection", "hideAllDayEvents", "showFullEventTitles", "autoScrollToNextEvent",
  "calendarAlertsEnabled", "musicActivityOverride", "privacyActivitiesEnabled", "weatherAlertsEnabled",
  "timerActivitiesEnabled", "agentStatusEnabled", "sportsActivitiesEnabled", "sportsScoreNotificationsEnabled",
  "sportsShowUpcoming", "weatherUseCurrentLocation", "weatherUseCelsius", "hideTitleBar",
  "settingsSidebarAlwaysMulticolor", "desktopSnowEnabled", "desktopSnowFullBottom", "desktopSnowHomeWidgets",
  "desktopSnowHomeSnowman", "desktopSnowDesktopSnowman", "desktopSnowPointerSweep", "desktopSnowAccumulation",
  "desktopSnowWindowEdges", "desktopWeatherFollowsForecast",
  'showToolsTab', 'showComputerConnectTab', 'showHomeAssistantTab', 'showWallpapersTab', 'openNotchOnHover', 'enableHaptics', 'weatherEnabled', 'showCalendar', 'liveActivitiesEnabled', 'agentUsageEnabled', 'lightsaberMusicBar', 'useCustomAccentColor']);
export const portableChoices = {
  mirrorShape: ["Rectangular", "Circular", "Rounded Rectangle", "Squircle", "Capsule"],
  notchHeightMode: ["Match menubar height", "Match real notch height", "Custom height"],
  nonNotchHeightMode: ["Match menubar height", "Match real notch height", "Custom height"],
  sliderUseAlbumArtColor: ["White", "Match album art", "Accent color"],
  mediaController: ["Now Playing", "Apple Music", "Spotify", "YouTube Music"],
  sneakPeekStyles: ["Default", "Inline"],
  optionKeyAction: ["Open System Settings", "Show HUD", "No Action"],
  selectedDownloadIndicatorStyle: ["Progress", "Percentage"],
  selectedDownloadIconStyle: ["Only app icon", "Only download icon", "Icon and app icon"],
  weatherTilePosition: ["front", "afterMusic", "end"],
  hideNotchOption: ["always", "nowPlayingOnly", "never"],
  liveActivityPriority: ["combined", "musicOnly", "agentOnly"],
  activityProfile: ["everything", "focus", "minimal", "entertainment"],
  sportsLeague: ["nba", "nfl", "mlb", "nhl", "mls", "wnba", "collegeFootball", "collegeBasketball"],
  starWarsVaderArtwork: ["lightsaber", "character"],
  lightsaberColorMode: ["theme", "albumArtwork", "custom"],
  desktopChristmasLights: ["off", "multicolor", "warmWhite", "redAndGreen", "blueAndWhite"],
  desktopSnowSeason: ["winterDawn", "holidayNight", "mapleAir", "blossomLight", "rainGarden", "woodlandBreeze", "coastalDrizzle"],
  dockReplacementOverflow: ["pages", "stack"],

  nonNotchPresentation: ['dynamicIsland', 'notch'],
  homeTileStyle: ['original', 'native'],
  performanceMode: ['balanced', 'lowImpact', 'automatic'],
};
const numericRanges = {"homeTileTransparency": [0, 1], "minimumHoverDuration": [0, 1], "nonNotchHeight": [0, 40], "notchHeight": [15, 45], "gestureSensitivity": [100, 300], "waitInterval": [0, 10], "musicControlSlotLimit": [3, 5], "calendarAlertLeadMinutes": [5, 30], "dockReplacementIconSize": [32, 64], "desktopSnowIntensity": [0.15, 1], "desktopSnowSpeed": [0.5, 1.8], "desktopSnowWind": [-1, 1], "desktopSnowMoundHeight": [0.4, 2], "desktopSnowMoundWidth": [0.5, 2], "desktopSnowMoundSpacing": [0.5, 2]};
const integerFields = new Set(["musicControlSlotLimit", "calendarAlertLeadMinutes"]);
const sequenceChoices = {"musicControlSlots": ["shuffle", "previous", "playPause", "next", "repeatMode", "volume", "favorite", "goBackward", "goForward", "none"], "sportsEnabledLeagues": ["nba", "nfl", "mlb", "nhl", "mls", "wnba", "collegeFootball", "collegeBasketball"]};
export const portableOnly = new Set([...portableBooleans, ...Object.keys(portableChoices),
  ...Object.keys(numericRanges), ...Object.keys(sequenceChoices), "customAccentHex"]);

export const booleans = new Set([
  'appIconFollowsTheme', 'automaticSeasonalThemes', 'seasonalHalloween', 'seasonalChristmas',
  'seasonalEaster', 'seasonalSpring', 'seasonalSummer',
  'weatherOnLiveTab', 'tileShowLabels', 'playerColorTinting', 'useMusicVisualizer',
  'showShuffleAndRepeat', 'coloredSpectrogram', 'showBatteryIndicator', 'showBatteryPercentage',
  'showPowerStatusIcons', 'hideBatteryWhenAbsent', 'hideCompletedReminders', ...portableBooleans,
]);
export const choices = {
  ...portableChoices,
  appTheme: ['system', 'autumn', 'halloween', 'christmas', 'winter', 'easter',
    'springBloom', 'summerCoast', 'nightSky', 'botanical', 'desertDusk', 'graphite',
    'starWars', 'starWarsDarkSide', 'starWarsLuke', 'starWarsObiWan', 'starWarsAhsoka',
    'starWarsYoda', 'starWarsMaceWindu', 'starWarsRey', 'starWarsVader', 'starWarsMaul',
    'whiteHouse', 'whiteHouseOvalOffice', 'whiteHouseEastRoom', 'whiteHouseBlueRoom',
    'whiteHouseRepublican', 'whiteHouseRepublicanOvalOffice', 'whiteHouseRepublicanEastRoom', 'whiteHouseRepublicanBlueRoom',
    'whiteHouseDemocrat', 'whiteHouseDemocratOvalOffice', 'whiteHouseDemocratEastRoom', 'whiteHouseDemocratBlueRoom',
    'whiteHouseChristmas', 'whiteHouseChristmasOvalOffice', 'whiteHouseChristmasEastRoom', 'whiteHouseChristmasBlueRoom',
    'whiteHouseRepublicanChristmas', 'whiteHouseRepublicanChristmasOvalOffice', 'whiteHouseRepublicanChristmasEastRoom', 'whiteHouseRepublicanChristmasBlueRoom',
    'whiteHouseDemocratChristmas', 'whiteHouseDemocratChristmasOvalOffice', 'whiteHouseDemocratChristmasEastRoom', 'whiteHouseDemocratChristmasBlueRoom',
    'cityNewYork', 'cityChicago', 'cityDetroit', 'cityBoston', 'cityPhiladelphia', 'cityWashingtonDC',
    'cityLosAngeles', 'citySanFrancisco', 'citySeattle', 'cityLasVegas', 'cityMiami', 'cityNewOrleans',
    'landmarkCapitol', 'landmarkLincolnMemorial', 'landmarkWashingtonMonument', 'landmarkJeffersonMemorial',
    'landmarkSmithsonianCastle', 'landmarkLibraryOfCongress', 'landmarkSupremeCourt', 'landmarkNationalCathedral',
    'landmarkStatueOfLiberty', 'landmarkIndependenceHall', 'landmarkOldStateHouse', 'landmarkAlamo'],
  appIconVariant: ['standard', 'autumn', 'halloween', 'christmas', 'winter', 'easter', 'whiteHouse',
    'whiteHouseRepublican', 'whiteHouseDemocrat', 'whiteHouseRepublicanChristmas', 'whiteHouseDemocratChristmas'],
  seasonHemisphere: ['northern', 'southern'],
  batteryPresentation: ['original', 'enhanced'],
  batteryIndicatorDisplay: ['iconOnly', 'percentageOnly', 'both'],
};
export const lists = new Set(['homeWidgetOrder', 'hiddenHomeWidgets']);
export const widgets = new Set(['music', 'calendar', 'weather', 'quickActions']);
const record = value => value !== null && typeof value === 'object' && !Array.isArray(value);
export function validDocument(value) {
  if (!record(value) || Object.keys(value).sort().join(',') !== 'schemaVersion,values' ||
      value.schemaVersion !== 1 || !record(value.values) || Object.keys(value.values).length > 160 ||
      new TextEncoder().encode(JSON.stringify(value)).length > 8192) return false;
  return Object.entries(value.values).every(([key, item]) => {
    if (booleans.has(key)) return typeof item === 'boolean';
    if (Object.hasOwn(choices, key)) return typeof item === 'string' && choices[key].includes(item);
    if (Object.hasOwn(numericRanges, key)) {
      const [minimum, maximum] = numericRanges[key];
      return typeof item === "number" && item >= minimum && item <= maximum &&
        (!integerFields.has(key) || Number.isInteger(item));
    }
    if (Object.hasOwn(sequenceChoices, key)) return Array.isArray(item) && item.length <= 10 &&
      (key === "musicControlSlots" || new Set(item).size === item.length) &&
      item.every(entry => sequenceChoices[key].includes(entry));
    if (key === "customAccentHex") return typeof item === "string" && /^#[A-Fa-f0-9]{8}$/.test(item);
    if (lists.has(key)) return Array.isArray(item) && item.length <= 4 &&
      new Set(item).size === item.length && item.every(entry => widgets.has(entry));
    return false;
  });
}
