use eframe::egui;
use std::fs::{self, File};
use std::io::{self, Read};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::mpsc::{self, Receiver, TryRecvError};

const KUMO_BG: egui::Color32 = egui::Color32::from_rgb(11, 17, 32);
const KUMO_SURFACE: egui::Color32 = egui::Color32::from_rgb(22, 32, 50);
const KUMO_ACCENT: egui::Color32 = egui::Color32::from_rgb(56, 189, 248);
const KUMO_TEXT: egui::Color32 = egui::Color32::from_rgb(248, 250, 252);
const KUMO_MUTED: egui::Color32 = egui::Color32::from_rgb(148, 163, 184);
const PREVIEW_BYTES: usize = 8 * 1024;
const PREVIEW_CHARS: usize = 2_000;

struct FileEntry {
    name: String,
    path: PathBuf,
    is_dir: bool,
    is_file: bool,
    size: u64,
}

struct Column {
    path: PathBuf,
    entries: Vec<FileEntry>,
    selected: Option<usize>,
    error: Option<String>,
}

impl Column {
    fn open(path: PathBuf) -> Self {
        let mut column = Self {
            path,
            entries: Vec::new(),
            selected: None,
            error: None,
        };
        match fs::read_dir(&column.path) {
            Ok(entries) => {
                column.entries = entries
                    .filter_map(Result::ok)
                    .map(|entry| {
                        let path = entry.path();
                        let metadata = fs::metadata(&path).ok();
                        FileEntry {
                            name: entry.file_name().to_string_lossy().into_owned(),
                            path,
                            is_dir: metadata.as_ref().is_some_and(|meta| meta.is_dir()),
                            is_file: metadata.as_ref().is_some_and(|meta| meta.is_file()),
                            size: metadata.map_or(0, |meta| meta.len()),
                        }
                    })
                    .collect();
                column.entries.sort_by(|a, b| {
                    b.is_dir
                        .cmp(&a.is_dir)
                        .then_with(|| a.name.to_lowercase().cmp(&b.name.to_lowercase()))
                        .then_with(|| a.name.cmp(&b.name))
                });
            }
            Err(error) => column.error = Some(error.to_string()),
        }
        column
    }
}

struct KumoFilerApp {
    columns: Vec<Column>,
    active: usize,
    reveal_selection: bool,
    preview_text: Option<String>,
    preview_open: bool,
    opening: Option<Receiver<Result<(), String>>>,
    open_error: Option<String>,
}

impl KumoFilerApp {
    fn new(cc: &eframe::CreationContext<'_>) -> Self {
        load_cjk_font(&cc.egui_ctx);
        let mut visuals = egui::Visuals::dark();
        visuals.panel_fill = KUMO_BG;
        visuals.window_fill = KUMO_SURFACE;
        visuals.selection.bg_fill = egui::Color32::from_rgb(20, 52, 72);
        visuals.selection.stroke = egui::Stroke::new(1.0_f32, KUMO_ACCENT);
        cc.egui_ctx.set_theme(egui::Theme::Dark);
        cc.egui_ctx.set_visuals(visuals);

        let start_dir = std::env::current_dir().unwrap_or_else(|_| PathBuf::from("."));
        let mut app = Self {
            columns: vec![Column::open(start_dir)],
            active: 0,
            reveal_selection: false,
            preview_text: None,
            preview_open: false,
            opening: None,
            open_error: None,
        };
        if !app.columns[0].entries.is_empty() {
            app.select(0, 0);
        }
        app
    }

    fn select(&mut self, column: usize, row: usize) {
        self.active = column;
        self.columns.truncate(column + 1);
        self.columns[column].selected = Some(row);
        self.reveal_selection = true;
        self.preview_text = None;

        let entry = &self.columns[column].entries[row];
        if entry.is_dir {
            let child = Column::open(entry.path.clone());
            self.columns.push(child);
        } else {
            self.preview_text = Some(Self::preview(entry));
        }
    }

    fn preview(entry: &FileEntry) -> String {
        let details = format!("{}\n{} bytes", entry.name, entry.size);
        if !entry.is_file {
            return details;
        }
        match read_preview(&entry.path) {
            Ok(Some(text)) if text.is_empty() => format!("{details}\n\nEmpty file"),
            Ok(Some(text)) => text,
            Ok(None) => format!("{details}\n\nBinary or non-UTF-8 file"),
            Err(error) => format!("{details}\n\nCannot read file: {error}"),
        }
    }

    fn enter_child(&mut self) {
        let child = self.active + 1;
        if let Some(column) = self.columns.get(child) {
            let selection = column
                .selected
                .or_else(|| (!column.entries.is_empty()).then_some(0));
            if let Some(row) = selection {
                self.select(child, row);
            } else {
                self.active = child;
                self.reveal_selection = true;
            }
        }
    }

    fn go_left(&mut self) {
        if self.active > 0 {
            let parent = self.active - 1;
            self.active = parent;
            self.columns.truncate(parent + 2);
            self.columns[parent + 1].selected = None;
            self.preview_text = None;
            self.reveal_selection = true;
        } else if let Some(parent) = self.columns[0].path.parent() {
            let mut column = Column::open(parent.to_path_buf());
            column.selected = column
                .entries
                .iter()
                .position(|entry| entry.path == self.columns[0].path);
            let selection = column.selected;
            self.columns = vec![column];
            self.preview_text = None;
            if let Some(row) = selection {
                self.select(0, row);
            }
        }
    }

    fn open_selection(&mut self, ctx: &egui::Context) {
        let column = &self.columns[self.active];
        let Some(entry) = column.selected.and_then(|index| column.entries.get(index)) else {
            return;
        };
        if entry.is_dir {
            self.enter_child();
        } else if entry.is_file && self.opening.is_none() {
            let path = entry.path.clone();
            let (sender, receiver) = mpsc::channel();
            let ctx = ctx.clone();
            self.opening = Some(receiver);
            self.open_error = None;
            std::thread::spawn(move || {
                let launcher = if cfg!(target_os = "windows") {
                    "explorer.exe"
                } else if cfg!(target_os = "macos") {
                    "open"
                } else {
                    "xdg-open"
                };
                let result = Command::new(launcher)
                    .arg(path)
                    .output()
                    .map_err(|error| format!("{launcher}: {error}"))
                    .and_then(|output| {
                        // Explorer can return 1 for a successful handoff to its existing process.
                        if output.status.success()
                            || (launcher == "explorer.exe" && output.status.code() == Some(1))
                        {
                            Ok(())
                        } else {
                            let error = String::from_utf8_lossy(&output.stderr);
                            Err(format!("{launcher}: {} {}", output.status, error.trim()))
                        }
                    });
                let _ = sender.send(result);
                ctx.request_repaint();
            });
        }
    }

    fn handle_keyboard(&mut self, ctx: &egui::Context) {
        use egui::Key;
        let (left, right, up, down, space, escape, enter) = ctx.input(|input| {
            let pressed = |key| input.key_pressed(key);
            (
                pressed(Key::ArrowLeft) || pressed(Key::H),
                pressed(Key::ArrowRight) || pressed(Key::L),
                pressed(Key::ArrowUp) || pressed(Key::K),
                pressed(Key::ArrowDown) || pressed(Key::J),
                input.events.iter().any(|event| {
                    matches!(
                        event,
                        egui::Event::Key {
                            key: Key::Space,
                            pressed: true,
                            repeat: false,
                            ..
                        }
                    )
                }),
                pressed(Key::Escape),
                pressed(Key::Enter),
            )
        });
        if self.preview_open {
            self.preview_open = !(space || escape);
        } else if space {
            self.preview_open = self.preview_text.is_some();
        } else if enter {
            self.open_selection(ctx);
        } else if left {
            self.go_left();
        } else if right {
            self.enter_child();
        } else if up || down {
            let column = &self.columns[self.active];
            if !column.entries.is_empty() {
                let next = column.selected.map_or(0, |row| {
                    if up {
                        row.saturating_sub(1)
                    } else {
                        (row + 1).min(column.entries.len() - 1)
                    }
                });
                if column.selected != Some(next) {
                    self.select(self.active, next);
                }
            }
        }
    }
}

impl eframe::App for KumoFilerApp {
    fn update(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        if let Some(opening) = &self.opening {
            match opening.try_recv() {
                Ok(result) => {
                    self.open_error = result.err();
                    self.opening = None;
                }
                Err(TryRecvError::Disconnected) => self.opening = None,
                Err(TryRecvError::Empty) => {}
            }
        }
        self.handle_keyboard(ctx);

        egui::TopBottomPanel::top("path_bar")
            .exact_height(28.0)
            .frame(egui::Frame::none().fill(KUMO_SURFACE).inner_margin(6.0))
            .show(ctx, |ui| {
                ui.horizontal(|ui| {
                    ui.colored_label(KUMO_ACCENT, "KumoFiler");
                    ui.separator();
                    ui.colored_label(KUMO_MUTED, "HJKL / Arrows · Space · Enter");
                    ui.separator();
                    let path = self.columns[self.active].path.display().to_string();
                    ui.add(
                        egui::Label::new(egui::RichText::new(&path).color(KUMO_TEXT)).truncate(),
                    )
                    .on_hover_text(path);
                });
            });

        if let Some(error) = &self.open_error {
            egui::TopBottomPanel::bottom("open_error").show(ctx, |ui| {
                ui.colored_label(egui::Color32::from_rgb(249, 115, 22), error);
            });
        }

        if let Some(preview) = &self.preview_text {
            egui::SidePanel::right("file_preview")
                .default_width(280.0)
                .min_width(160.0)
                .frame(egui::Frame::none().fill(KUMO_SURFACE).inner_margin(10.0))
                .show(ctx, |ui| {
                    ui.colored_label(KUMO_ACCENT, "Preview");
                    ui.separator();
                    egui::ScrollArea::vertical()
                        .id_salt("file_preview_scroll")
                        .show(ui, |ui| {
                            let text = egui::RichText::new(preview).monospace().color(KUMO_TEXT);
                            ui.add(egui::Label::new(text).wrap());
                        });
                });
        }

        let mut clicked = None;
        egui::CentralPanel::default()
            .frame(egui::Frame::none().fill(KUMO_BG).inner_margin(6.0))
            .show(ctx, |ui| {
                ui.add_enabled_ui(!self.preview_open, |ui| {
                    egui::ScrollArea::horizontal()
                        .id_salt("columns")
                        .show(ui, |ui| {
                            ui.horizontal_top(|ui| {
                                let height = (ui.available_height() - 12.0).max(0.0);
                                for (column_index, column) in self.columns.iter().enumerate() {
                                    let reveal =
                                        self.reveal_selection && column_index == self.active;
                                    if let Some((row, enter)) =
                                        show_column(ui, column, height, reveal)
                                    {
                                        clicked = Some((column_index, row, enter));
                                    }
                                }
                            });
                        });
                });
            });
        self.reveal_selection = false;

        if let Some((column, row, enter)) = clicked {
            self.select(column, row);
            if enter {
                self.open_selection(ctx);
            }
            ctx.request_repaint();
        }

        if let Some(preview) = &self.preview_text {
            if self.preview_open {
                egui::Window::new("Quick Preview")
                    .open(&mut self.preview_open)
                    .collapsible(false)
                    .default_size([560.0, 360.0])
                    .show(ctx, |ui| {
                        egui::ScrollArea::vertical().show(ui, |ui| {
                            let text = egui::RichText::new(preview).monospace().color(KUMO_TEXT);
                            ui.add(egui::Label::new(text).wrap());
                        });
                    });
            }
        }
    }
}

fn show_column(
    ui: &mut egui::Ui,
    column: &Column,
    height: f32,
    reveal: bool,
) -> Option<(usize, bool)> {
    let mut clicked = None;
    let panel = egui::Frame::none()
        .fill(KUMO_SURFACE)
        .rounding(6.0)
        .inner_margin(6.0)
        .show(ui, |ui| {
            ui.vertical(|ui| {
                ui.set_width(230.0);
                ui.set_height(height);
                ui.style_mut().wrap_mode = Some(egui::TextWrapMode::Truncate);
                let title = column.path.file_name().unwrap_or(column.path.as_os_str());
                ui.colored_label(KUMO_ACCENT, title.to_string_lossy());
                ui.separator();
                if let Some(error) = &column.error {
                    ui.add(egui::Label::new(egui::RichText::new(error).color(KUMO_MUTED)).wrap());
                } else if column.entries.is_empty() {
                    ui.colored_label(KUMO_MUTED, "Empty folder");
                }
                egui::ScrollArea::vertical()
                    .id_salt(&column.path)
                    .show(ui, |ui| {
                        for (row, entry) in column.entries.iter().enumerate() {
                            let selected = column.selected == Some(row);
                            let icon = if entry.is_dir { "📁" } else { "📄" };
                            let name = egui::RichText::new(format!("{icon} {}", entry.name))
                                .color(if selected { KUMO_ACCENT } else { KUMO_TEXT });
                            let response = ui
                                .selectable_label(selected, name)
                                .on_hover_text(entry.path.display().to_string());
                            if reveal && selected {
                                response.scroll_to_me(None);
                            }
                            if response.clicked() {
                                clicked = Some((row, response.double_clicked()));
                            }
                        }
                    });
            });
        });
    if reveal {
        panel.response.scroll_to_me(None);
    }
    clicked
}

fn read_preview(path: &Path) -> io::Result<Option<String>> {
    let mut bytes = Vec::new();
    File::open(path)?
        .take((PREVIEW_BYTES + 1) as u64)
        .read_to_end(&mut bytes)?;
    let limited = bytes.len() > PREVIEW_BYTES;
    bytes.truncate(PREVIEW_BYTES);
    if bytes.contains(&0) {
        return Ok(None);
    }
    let content = match std::str::from_utf8(&bytes) {
        Ok(text) => text,
        Err(error) if limited && error.error_len().is_none() => {
            std::str::from_utf8(&bytes[..error.valid_up_to()]).unwrap_or_default()
        }
        Err(_) => return Ok(None),
    };
    let mut preview: String = content.chars().take(PREVIEW_CHARS).collect();
    if limited || preview.len() < content.len() {
        preview.push_str("\n\n…");
    }
    Ok(Some(preview))
}

fn load_cjk_font(ctx: &egui::Context) {
    let font = std::env::var_os("WINDIR")
        .and_then(|dir| fs::read(PathBuf::from(dir).join("Fonts/malgun.ttf")).ok())
        .or_else(|| fs::read("/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc").ok());
    if let Some(font) = font {
        let mut fonts = egui::FontDefinitions::default();
        let name = "kumo-cjk";
        fonts
            .font_data
            .insert(name.into(), egui::FontData::from_owned(font));
        for family in fonts.families.values_mut() {
            family.push(name.into());
        }
        ctx.set_fonts(fonts);
    }
}

fn main() -> eframe::Result<()> {
    let options = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default()
            .with_inner_size([960.0, 560.0])
            .with_title("KumoFiler - Aokumo Rin Edition"),
        ..Default::default()
    };
    eframe::run_native(
        "KumoFiler",
        options,
        Box::new(|cc| Ok(Box::new(KumoFilerApp::new(cc)))),
    )
}
