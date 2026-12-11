use eframe::egui;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::mpsc::{self, Receiver, TryRecvError};
use std::time::{Duration, Instant};

const KUMO_BG: egui::Color32 = egui::Color32::from_rgb(11, 17, 32);
const KUMO_SURFACE: egui::Color32 = egui::Color32::from_rgb(22, 32, 50);
const KUMO_ACCENT: egui::Color32 = egui::Color32::from_rgb(56, 189, 248);
const KUMO_OVEN: egui::Color32 = egui::Color32::from_rgb(249, 115, 22);
const KUMO_TEXT: egui::Color32 = egui::Color32::from_rgb(248, 250, 252);
const KUMO_MUTED: egui::Color32 = egui::Color32::from_rgb(148, 163, 184);
const SENSOR_INTERVAL: Duration = Duration::from_secs(1);
const LINUX: bool = cfg!(target_os = "linux");
const NO_TURBO: &str = "/sys/devices/system/cpu/intel_pstate/no_turbo";
const TURBO_HELPER: &str = "/usr/local/sbin/kumoos-turbo";

#[derive(Clone, Copy)]
struct Controls {
    oven: bool,
    brightness: u32,
    volume: u32,
    wifi: bool,
    bluetooth: bool,
}

enum Control {
    Brightness(u32),
    Volume(u32),
    Wifi(bool),
    Bluetooth(bool),
    Turbo(bool),
}

enum Pending {
    Read(Receiver<Controls>),
    Apply(Receiver<Result<(), String>>),
}

struct KumoTrayApp {
    controls: Controls,
    applied: Controls,
    battery_preview: bool,
    cpu_temp: Option<f32>,
    fan_rpm: Option<u32>,
    next_sample: Instant,
    pending: Option<Pending>,
    status: Option<String>,
}

impl KumoTrayApp {
    fn new(cc: &eframe::CreationContext<'_>) -> Self {
        load_cjk_font(&cc.egui_ctx);
        let mut visuals = egui::Visuals::dark();
        visuals.panel_fill = KUMO_BG;
        visuals.window_fill = KUMO_SURFACE;
        cc.egui_ctx.set_theme(egui::Theme::Dark);
        cc.egui_ctx.set_visuals(visuals);

        let controls = Controls {
            oven: false,
            brightness: 65,
            volume: 40,
            wifi: true,
            bluetooth: false,
        };
        let pending = LINUX.then(|| {
            let (sender, receiver) = mpsc::channel();
            let ctx = cc.egui_ctx.clone();
            std::thread::spawn(move || {
                let _ = sender.send(read_controls(controls));
                ctx.request_repaint();
            });
            Pending::Read(receiver)
        });
        Self {
            controls,
            applied: controls,
            battery_preview: true,
            cpu_temp: None,
            fan_rpm: None,
            next_sample: Instant::now(),
            pending,
            status: None,
        }
    }

    fn update_pending(&mut self) {
        match &self.pending {
            Some(Pending::Read(receiver)) => match receiver.try_recv() {
                Ok(controls) => {
                    self.controls = controls;
                    self.applied = controls;
                    self.pending = None;
                }
                Err(TryRecvError::Disconnected) => self.pending = None,
                Err(TryRecvError::Empty) => {}
            },
            Some(Pending::Apply(receiver)) => {
                let result = match receiver.try_recv() {
                    Ok(result) => result,
                    Err(TryRecvError::Empty) => return,
                    Err(TryRecvError::Disconnected) => {
                        Err("장치 제어 작업이 중단되었습니다.".into())
                    }
                };
                match result {
                    Ok(()) => self.applied = self.controls,
                    Err(error) => {
                        self.controls = self.applied;
                        self.status = Some(error);
                    }
                }
                self.pending = None;
            }
            None => {}
        }
    }

    fn apply(&mut self, ctx: &egui::Context, change: Control) {
        self.status = None;
        if !LINUX {
            self.applied = self.controls;
            ctx.request_repaint();
            return;
        }
        let (sender, receiver) = mpsc::channel();
        let ctx = ctx.clone();
        std::thread::spawn(move || {
            let _ = sender.send(apply_control(change));
            ctx.request_repaint();
        });
        self.pending = Some(Pending::Apply(receiver));
    }
}

impl eframe::App for KumoTrayApp {
    fn update(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        self.update_pending();
        let now = Instant::now();
        if now >= self.next_sample {
            if LINUX {
                self.cpu_temp = read_cpu_temp();
                self.fan_rpm = read_fan_rpm();
                if self.pending.is_none() {
                    if let Some(oven) = read_turbo() {
                        self.controls.oven = oven;
                        self.applied.oven = oven;
                    }
                }
            }
            self.next_sample = now + SENSOR_INTERVAL;
        }
        ctx.request_repaint_after(self.next_sample.saturating_duration_since(now));

        let temp = if LINUX {
            self.cpu_temp
        } else {
            Some(if self.controls.oven { 68.5 } else { 44.2 })
        };
        let hot = temp.is_some_and(|temperature| temperature > 65.0);
        let (status, color) = if hot {
            ("▲ OVEN WARNING", KUMO_OVEN)
        } else if self.controls.oven {
            ("▲ OVEN MODE", KUMO_OVEN)
        } else {
            ("✦ FREEZER MODE", KUMO_ACCENT)
        };
        let fan = if LINUX {
            self.fan_rpm
        } else {
            Some(if self.controls.oven { 4120 } else { 1350 })
        };
        let mut change = None;
        let busy = self.pending.is_some();

        egui::CentralPanel::default()
            .frame(egui::Frame::none().fill(KUMO_BG).inner_margin(14.0))
            .show(ctx, |ui| {
                egui::ScrollArea::vertical().show(ui, |ui| {
                    ui.horizontal(|ui| {
                        ui.heading(egui::RichText::new("KumoTray").color(KUMO_TEXT));
                        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                            ui.label(egui::RichText::new(status).color(color).strong());
                        });
                    });
                    ui.add_space(10.0);

                    card(ui, |ui| {
                        ui.columns(2, |columns| {
                            columns[0].colored_label(KUMO_MUTED, "CPU 패키지 온도");
                            let temperature =
                                temp.map_or_else(|| "—".into(), |value| format!("{value:.1}°C"));
                            columns[0]
                                .label(egui::RichText::new(temperature).size(28.0).color(color));
                            columns[1].colored_label(KUMO_MUTED, "쿨링팬");
                            let speed =
                                fan.map_or_else(|| "—".into(), |value| format!("{value} RPM"));
                            columns[1].colored_label(KUMO_TEXT, speed);
                        });
                        ui.add_space(6.0);
                        ui.separator();
                        let enabled = !busy && (!LINUX || Path::new(NO_TURBO).exists());
                        if ui
                            .add_enabled(
                                enabled,
                                egui::Checkbox::new(&mut self.controls.oven, "터보 부스트"),
                            )
                            .changed()
                        {
                            change = Some(Control::Turbo(self.controls.oven));
                        }
                    });
                    ui.add_space(10.0);

                    ui.add_enabled_ui(!busy, |ui| {
                        card(ui, |ui| {
                            ui.horizontal_wrapped(|ui| {
                                if ui.toggle_value(&mut self.controls.wifi, "Wi-Fi").changed() {
                                    change = Some(Control::Wifi(self.controls.wifi));
                                }
                                if ui
                                    .toggle_value(&mut self.controls.bluetooth, "Bluetooth")
                                    .changed()
                                {
                                    change = Some(Control::Bluetooth(self.controls.bluetooth));
                                }
                                if LINUX {
                                    ui.add_enabled(false, egui::Button::new("80% 충전 제한"))
                                        .on_disabled_hover_text(
                                            "이 기기의 충전 제한은 이 패널에서 설정할 수 없습니다.",
                                        );
                                } else {
                                    ui.toggle_value(&mut self.battery_preview, "80% 충전 제한");
                                }
                            });
                        });
                        ui.add_space(10.0);
                        card(ui, |ui| {
                            ui.horizontal(|ui| {
                                ui.colored_label(KUMO_TEXT, "화면 밝기");
                                let response = ui.add(
                                    egui::Slider::new(&mut self.controls.brightness, 5..=100)
                                        .suffix("%"),
                                );
                                if response.drag_stopped()
                                    || (response.changed() && !response.dragged())
                                {
                                    change = Some(Control::Brightness(self.controls.brightness));
                                }
                            });
                            ui.add_space(6.0);
                            ui.horizontal(|ui| {
                                ui.colored_label(KUMO_TEXT, "볼륨 출력");
                                let response = ui.add(
                                    egui::Slider::new(&mut self.controls.volume, 0..=100)
                                        .suffix("%"),
                                );
                                if response.drag_stopped()
                                    || (response.changed() && !response.dragged())
                                {
                                    change = Some(Control::Volume(self.controls.volume));
                                }
                            });
                        });
                    });

                    if !LINUX || busy || self.status.is_some() {
                        ui.add_space(8.0);
                        if let Some(status) = &self.status {
                            ui.colored_label(KUMO_OVEN, status);
                        } else if busy {
                            ui.colored_label(KUMO_MUTED, "장치 상태를 확인하는 중…");
                        } else {
                            ui.colored_label(
                                KUMO_MUTED,
                                "Windows 미리보기 · 센서와 장치 제어는 모의 동작입니다.",
                            );
                        }
                    }
                });
            });

        if let Some(change) = change {
            self.apply(ctx, change);
        }
    }
}

fn card(ui: &mut egui::Ui, contents: impl FnOnce(&mut egui::Ui)) {
    let width = (ui.available_width() - 24.0).max(0.0);
    egui::Frame::none()
        .fill(KUMO_SURFACE)
        .rounding(8.0)
        .inner_margin(12.0)
        .show(ui, |ui| {
            ui.set_width(width);
            contents(ui);
        });
}

fn read_cpu_temp() -> Option<f32> {
    fs::read_dir("/sys/devices/platform/coretemp.0/hwmon")
        .ok()?
        .filter_map(Result::ok)
        .find_map(|entry| read_number(&entry.path().join("temp1_input")))
        .map(|milli| milli as f32 / 1000.0)
}

fn read_fan_rpm() -> Option<u32> {
    fs::read_dir("/sys/class/hwmon")
        .ok()
        .into_iter()
        .flatten()
        .filter_map(Result::ok)
        .map(|entry| entry.path())
        .find(|path| {
            fs::read_to_string(path.join("name")).is_ok_and(|name| name.trim() == "applesmc")
        })
        .and_then(|path| read_number(&path.join("fan1_input")))
        .or_else(|| read_number(Path::new("/sys/devices/platform/applesmc.768/fan1_input")))
}

fn read_number(path: &Path) -> Option<u32> {
    fs::read_to_string(path).ok()?.trim().parse().ok()
}

fn read_turbo() -> Option<bool> {
    match read_number(Path::new(NO_TURBO)) {
        Some(0) => Some(true),
        Some(1) => Some(false),
        _ => None,
    }
}

fn read_controls(mut controls: Controls) -> Controls {
    if let Ok(brightness) = run(
        "brightnessctl",
        &["--class=backlight", "--machine-readable", "info"],
    ) {
        if let Some(level) = brightness
            .lines()
            .next()
            .and_then(|line| line.split(',').nth(3))
        {
            controls.brightness = level
                .trim_end_matches('%')
                .parse::<u32>()
                .unwrap_or(controls.brightness)
                .clamp(5, 100);
        }
    }
    if let Ok(volume) = run("wpctl", &["get-volume", "@DEFAULT_AUDIO_SINK@"]) {
        if let Some(level) = volume
            .split_whitespace()
            .nth(1)
            .and_then(|level| level.parse::<f32>().ok())
        {
            controls.volume = (level * 100.0).round().clamp(0.0, 100.0) as u32;
        }
    }
    if let Ok(wifi) = run("nmcli", &["radio", "wifi"]) {
        controls.wifi = wifi.trim() == "enabled";
    }
    if let Ok(bluetooth) = run("bluetoothctl", &["--timeout", "4", "show"]) {
        controls.bluetooth = bluetooth.lines().any(|line| line.trim() == "Powered: yes");
    }
    controls.oven = read_turbo().unwrap_or(controls.oven);
    controls
}

fn apply_control(change: Control) -> Result<(), String> {
    match change {
        Control::Brightness(level) => run(
            "brightnessctl",
            &["--class=backlight", "set", &format!("{level}%")],
        ),
        Control::Volume(level) => run(
            "wpctl",
            &["set-volume", "@DEFAULT_AUDIO_SINK@", &format!("{level}%")],
        ),
        Control::Wifi(enabled) => run(
            "nmcli",
            &["radio", "wifi", if enabled { "on" } else { "off" }],
        ),
        Control::Bluetooth(enabled) => run(
            "bluetoothctl",
            &[
                "--timeout",
                "4",
                "power",
                if enabled { "on" } else { "off" },
            ],
        ),
        Control::Turbo(enabled) => run(
            "pkexec",
            &[
                "--disable-internal-agent",
                TURBO_HELPER,
                if enabled { "on" } else { "off" },
            ],
        ),
    }
    .map(|_| ())
}

fn run(program: &str, args: &[&str]) -> Result<String, String> {
    let output = Command::new(program)
        .args(args)
        .env("LC_ALL", "C")
        .output()
        .map_err(|error| format!("{program}: {error}"))?;
    if output.status.success() {
        Ok(String::from_utf8_lossy(&output.stdout).into_owned())
    } else {
        let message = String::from_utf8_lossy(&output.stderr);
        let message = message.trim();
        if message.is_empty() {
            Err(format!("{program}: {}", output.status))
        } else {
            Err(format!("{program}: {message}"))
        }
    }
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
            .with_inner_size([370.0, 340.0])
            .with_title("KumoTray - Freezer Control Center"),
        ..Default::default()
    };
    eframe::run_native(
        "KumoTray",
        options,
        Box::new(|cc| Ok(Box::new(KumoTrayApp::new(cc)))),
    )
}
