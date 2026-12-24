//! The user's settings, kept as JSON in the registry.

use crate::win::wide;
use serde::{Deserialize, Serialize};
use std::ptr::{null, null_mut};
use windows_sys::Win32::System::Registry::*;

pub const KEY: &str = r"SOFTWARE\CodeGator\FirefliesScreenSaver";
const VALUE: &str = "AppOptions";
/// Far more than any settings need, in bytes.
const LARGEST: usize = 1 << 20;

/// Each quality's name, and the share of the screen's pixels it draws, each way.
pub const QUALITIES: [(&str, f32); 3] = [("Low", 0.5), ("Medium", 0.75), ("High", 1.0)];

/// The choices for "Snow", with what the saver makes of each.
pub const SNOWFALL: [(&str, f32); 3] = [("Light", 0.5), ("Steady", 1.0), ("Heavy", 2.0)];

/// The choices for "Thaw After", likewise.
pub const THAW_AFTER: [(&str, f32); 3] = [
    ("4 minutes", 240.0),
    ("8 minutes", 480.0),
    ("16 minutes", 960.0),
];

/// How long before the screen goes dark, in minutes; 0 for never.
pub const DARK_AFTER: [(&str, u32); 4] = [
    ("15 minutes", 15),
    ("30 minutes", 30),
    ("1 hour", 60),
    ("Never", 0),
];

pub const ACTIVITY: std::ops::RangeInclusive<i32> = 1..=5;
/// What each step of the activity setting multiplies the speed by.
const PACE: [f32; 5] = [0.5, 0.75, 1.0, 1.4, 2.0];

pub const HOT_SECONDS: std::ops::RangeInclusive<i32> = 1..=10;

/// The corners that can start the screen saver, with their names.
pub const CORNERS: [(&str, Corner); 5] = [
    ("Off", Corner::Off),
    ("Top left", Corner::TopLeft),
    ("Top right", Corner::TopRight),
    ("Bottom left", Corner::BottomLeft),
    ("Bottom right", Corner::BottomRight),
];

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Corner {
    Off,
    TopLeft,
    TopRight,
    BottomLeft,
    BottomRight,
}

fn corner_named(name: &str) -> Corner {
    CORNERS
        .iter()
        .find(|(n, _)| *n == name)
        .map_or(Corner::Off, |&(_, corner)| corner)
}

/// The number that goes with a name in one of the lists above, or the usual one.
fn value(list: &[(&str, f32)], name: &str, usual: usize) -> f32 {
    list.iter()
        .find(|item| item.0 == name)
        .map_or(list[usual].1, |item| item.1)
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "PascalCase", default)]
pub struct Options {
    /// One of the names in `QUALITIES`.
    pub quality: String,
    /// One of the names in `SNOWFALL`.
    pub snowfall: String,
    /// From calm to lively.
    pub activity: i32,
    /// One of the names in `THAW_AFTER`.
    pub thaw_after: String,
    /// One of the times in `DARK_AFTER`.
    pub dark_minutes: u32,
    /// One of the names in `CORNERS`.
    pub hot_corner: String,
    /// How long the mouse rests in the corner before the saver starts.
    pub hot_seconds: i32,
    /// One of the names in `CORNERS`: while the mouse rests here, the screen saver does not start.
    pub block_corner: String,
    /// Whether the hot corner leaves things alone while a program is full screen, a presentation
    /// is on, or Windows has notifications turned off.
    pub spare_busy: bool,
    /// Whether the screen saver is dimmer, and does less work, while the computer runs on its
    /// battery.
    pub battery_saver: bool,
}

impl Default for Options {
    fn default() -> Self {
        Self {
            quality: "High".to_string(),
            snowfall: SNOWFALL[1].0.to_string(),
            activity: 3,
            thaw_after: THAW_AFTER[1].0.to_string(),
            dark_minutes: 30,
            hot_corner: "Off".to_string(),
            hot_seconds: 3,
            block_corner: "Off".to_string(),
            spare_busy: true,
            battery_saver: true,
        }
    }
}

impl Options {
    /// Reads JSON, falling back to the default for each setting that is missing or unusable, so
    /// that one bad value does not take the rest with it.
    pub fn from_json(json: &str) -> Self {
        let mut options = Self::default();
        let Ok(serde_json::Value::Object(map)) = serde_json::from_str(json) else {
            return options;
        };
        fn take<T: serde::de::DeserializeOwned>(
            map: &serde_json::Map<String, serde_json::Value>,
            name: &str,
            slot: &mut T,
        ) {
            if let Some(value) = map.get(name).and_then(|v| T::deserialize(v).ok()) {
                *slot = value;
            }
        }
        take(&map, "Quality", &mut options.quality);
        take(&map, "Snowfall", &mut options.snowfall);
        take(&map, "Activity", &mut options.activity);
        take(&map, "ThawAfter", &mut options.thaw_after);
        take(&map, "DarkMinutes", &mut options.dark_minutes);
        take(&map, "HotCorner", &mut options.hot_corner);
        take(&map, "HotSeconds", &mut options.hot_seconds);
        take(&map, "BlockCorner", &mut options.block_corner);
        take(&map, "SpareBusy", &mut options.spare_busy);
        take(&map, "BatterySaver", &mut options.battery_saver);
        options.hot_seconds = options
            .hot_seconds
            .clamp(*HOT_SECONDS.start(), *HOT_SECONDS.end());
        options.activity = options.activity.clamp(*ACTIVITY.start(), *ACTIVITY.end());
        if !DARK_AFTER.iter().any(|&(_, m)| m == options.dark_minutes) {
            options.dark_minutes = Self::default().dark_minutes;
        }
        options
    }

    pub fn corner(&self) -> Corner {
        corner_named(&self.hot_corner)
    }

    pub fn blocking_corner(&self) -> Corner {
        corner_named(&self.block_corner)
    }

    /// The share of the screen's pixels to draw, each way.
    pub fn detail(&self) -> f32 {
        QUALITIES
            .iter()
            .find(|q| q.0 == self.quality)
            .map_or(1.0, |q| q.1)
    }

    pub fn pace(&self) -> f32 {
        PACE[(self.activity - 1).clamp(0, 4) as usize]
    }

    pub fn snowfall(&self) -> f32 {
        value(&SNOWFALL, &self.snowfall, 1)
    }

    pub fn thaw_after(&self) -> f32 {
        value(&THAW_AFTER, &self.thaw_after, 1)
    }

    /// How long the screen saver shows before going dark, in seconds.
    pub fn dark_after(&self) -> Option<f32> {
        (self.dark_minutes > 0).then_some(self.dark_minutes as f32 * 60.0)
    }

    pub fn dark_name(&self) -> &'static str {
        DARK_AFTER
            .iter()
            .find(|d| d.1 == self.dark_minutes)
            .map_or(DARK_AFTER[1].0, |d| d.0)
    }

    pub fn load() -> Self {
        Self::stored(KEY).unwrap_or_default()
    }

    /// What is saved under a registry key of the user's, if anything.
    pub fn stored(key: &str) -> Option<Self> {
        let (key, value) = (wide(key), wide(VALUE));
        // Ask how large the value is first, so that none is cut off.
        let mut bytes = 0u32;
        // SAFETY: The strings are NUL terminated. No buffer is given, so only the size is written,
        // to `bytes`.
        let status = unsafe {
            RegGetValueW(
                HKEY_CURRENT_USER,
                key.as_ptr(),
                value.as_ptr(),
                RRF_RT_REG_SZ,
                null_mut(),
                null_mut(),
                &mut bytes,
            )
        };
        if status != 0 || bytes as usize > LARGEST {
            return None;
        }
        let mut buffer = vec![0u16; bytes as usize / 2 + 1];
        bytes = (buffer.len() * 2) as u32;
        // SAFETY: The strings are NUL terminated, and `bytes` is the size of `buffer`, so the value
        // cannot overrun it.
        let status = unsafe {
            RegGetValueW(
                HKEY_CURRENT_USER,
                key.as_ptr(),
                value.as_ptr(),
                RRF_RT_REG_SZ,
                null_mut(),
                buffer.as_mut_ptr().cast(),
                &mut bytes,
            )
        };
        if status != 0 {
            return None;
        }
        let text = String::from_utf16_lossy(&buffer[..(bytes as usize / 2).min(buffer.len())]);
        Some(Self::from_json(text.trim_end_matches('\0')))
    }

    pub fn save(&self) -> std::io::Result<()> {
        let json = wide(&serde_json::to_string(self)?);
        let (key, value) = (wide(KEY), wide(VALUE));
        let mut handle: HKEY = null_mut();
        // SAFETY: The string is NUL terminated, and `handle` is a local for the call to fill.
        let mut status = unsafe {
            RegCreateKeyExW(
                HKEY_CURRENT_USER,
                key.as_ptr(),
                0,
                null(),
                0,
                KEY_WRITE,
                null(),
                &mut handle,
                null_mut(),
            )
        };
        if status == 0 {
            // SAFETY: `handle` was just opened, and the size is that of `json` in bytes.
            status = unsafe {
                RegSetValueExW(
                    handle,
                    value.as_ptr(),
                    0,
                    REG_SZ,
                    json.as_ptr().cast(),
                    size_of_val(json.as_slice()) as u32,
                )
            };
            // SAFETY: `handle` is open, and is not used again.
            unsafe { RegCloseKey(handle) };
        }
        match status {
            0 => Ok(()),
            code => Err(std::io::Error::from_raw_os_error(code as i32)),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn round_trips() {
        let json = concat!(
            r#"{"Quality":"Low","Snowfall":"Heavy","Activity":5,"ThawAfter":"4 minutes","#,
            r#""DarkMinutes":0,"HotCorner":"Top right","HotSeconds":4,"#,
            r#""BlockCorner":"Bottom left","SpareBusy":false,"BatterySaver":false}"#
        );
        let options = Options::from_json(json);
        assert_eq!((options.detail(), options.snowfall()), (0.5, 2.0));
        assert_eq!(options.thaw_after(), 240.0);
        assert_eq!(options.dark_after(), None);
        assert_eq!(options.corner(), Corner::TopRight);
        assert_eq!(options.blocking_corner(), Corner::BottomLeft);
        assert_eq!(serde_json::to_string(&options).unwrap(), json);
    }

    #[test]
    fn survives_bad_values() {
        assert_eq!(Options::from_json(""), Options::default());
        assert_eq!(Options::from_json("not json"), Options::default());
        let options =
            Options::from_json(r#"{"Quality":"Ultra","Snowfall":7,"Activity":99,"DarkMinutes":1}"#);
        assert_eq!((options.detail(), options.snowfall()), (1.0, 1.0));
        assert_eq!(options.activity, 5);
        assert_eq!(options.dark_after(), Some(1800.0));
    }
}
