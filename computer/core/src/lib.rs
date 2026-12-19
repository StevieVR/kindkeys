//! ReThink for Computers: checks a child's iPhone from its encrypted backups, the way Bark's computer app does, and
//! tells the parent about worrying messages through ReThink. Everything is read on this computer; only alerts are sent.

pub mod api;
pub mod backup;
pub mod check;
pub mod classifier;
pub mod heic;
pub mod iphone;
pub mod messages;
pub mod photos;
pub mod store;
pub mod topics;
pub mod wifi;

pub use check::{CheckError, Checker, Report, Stage};
