use block2::RcBlock;
use objc2::MainThreadMarker;
use objc2_app_kit::{
    NSApplication, NSModalResponse, NSModalResponseCancel, NSModalResponseOK, NSOpenPanel, NSWindow,
};
use objc2_foundation::NSString;
use serde::{Deserialize, Serialize};
use std::{
    ffi::{CStr, OsStr},
    fs::{self, DirBuilder, File, OpenOptions},
    io::{self, Read, Write},
    os::{
        fd::{AsRawFd, FromRawFd},
        unix::{
            ffi::OsStrExt,
            fs::{DirBuilderExt, OpenOptionsExt},
        },
    },
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Mutex,
    },
};
use tauri::{
    async_runtime, ipc::Response, AppHandle, DragDropEvent, Emitter, Manager, State, WebviewUrl,
    WebviewWindow, WebviewWindowBuilder, WindowEvent,
};
use uuid::Uuid;

const LABEL: &str = "models";
const PET_LABEL: &str = "pet";
const DRAG_EVENT: &str = "model-library-drag";
const MANIFEST_LIMIT: usize = 64 * 1024;
const GLB_LIMIT: usize = 25 * 1024 * 1024;

pub struct ModelLibrary {
    directory: PathBuf,
    pending: Mutex<Pending>,
    picking: AtomicBool,
}

#[derive(Default)]
struct Pending {
    generation: u64,
    draft: Option<Arc<Draft>>,
    drop: Option<(Uuid, PathBuf)>,
}

#[derive(Clone, Serialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
enum ModelDrag {
    Enter,
    Leave,
    Drop { token: String },
    Error { message: &'static str },
}

struct Draft {
    id: String,
    name: String,
    manifest: String,
    glb: Vec<u8>,
}

#[derive(Serialize)]
pub struct ModelPreview {
    id: String,
    manifest: String,
}

#[derive(Default, Deserialize, Serialize)]
pub struct ModelIndex {
    selected: Option<String>,
    models: Vec<ModelSummary>,
}

#[derive(Deserialize, Serialize)]
struct ModelSummary {
    id: String,
    name: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ModelHeader {
    schema_version: u32,
    name: String,
}

impl ModelLibrary {
    pub fn new(directory: PathBuf) -> Self {
        Self {
            directory,
            pending: Mutex::default(),
            picking: AtomicBool::new(false),
        }
    }

    fn generation(&self) -> u64 {
        self.pending.lock().unwrap().generation
    }

    fn clear_pending(&self) {
        let mut pending = self.pending.lock().unwrap();
        pending.generation = pending.generation.wrapping_add(1);
        pending.draft = None;
        pending.drop = None;
    }

    fn register_drop(&self, paths: &[PathBuf]) -> Result<String, &'static str> {
        let mut pending = self.pending.lock().unwrap();
        pending.drop = None;
        let [source] = paths else {
            return Err("每次请拖入一个含有 model.json 和 pet.glb 的文件夹。");
        };
        let token = Uuid::new_v4();
        pending.drop = Some((token, source.clone()));
        Ok(token.to_string())
    }

    fn take_drop(&self, token: &str) -> Result<(PathBuf, u64), &'static str> {
        let expired = "这次拖放已失效，请重新拖入模型包文件夹。";
        let token = Uuid::parse_str(token).map_err(|_| expired)?;
        let mut pending = self.pending.lock().unwrap();
        if !pending.drop.as_ref().is_some_and(|(id, _)| *id == token) {
            return Err(expired);
        }
        let (_, source) = pending.drop.take().ok_or(expired)?;
        Ok((source, pending.generation))
    }

    fn draft(&self, id: &str) -> Option<Arc<Draft>> {
        self.pending
            .lock()
            .unwrap()
            .draft
            .as_ref()
            .filter(|draft| draft.id == id)
            .cloned()
    }

    fn discard(&self, id: &str) {
        let mut pending = self.pending.lock().unwrap();
        if pending.draft.as_ref().is_some_and(|draft| draft.id == id) {
            pending.draft = None;
        }
    }

    fn stage(&self, source: &Path, generation: u64) -> io::Result<ModelPreview> {
        let source = open_directory(source).map_err(|_| {
            io::Error::new(io::ErrorKind::InvalidInput, "无法打开所选模型包文件夹。")
        })?;
        let manifest = read_manifest(&source)?;
        let header: ModelHeader = serde_json::from_str(&manifest).map_err(|error| {
            io::Error::new(
                io::ErrorKind::InvalidData,
                format!("model.json 格式有误（{error}）。"),
            )
        })?;
        if header.schema_version != 1 {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "model.json 的 schemaVersion 必须为 1。",
            ));
        }
        let name = header.name.trim();
        if name.is_empty() {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "model.json 需要填写模型名称。",
            ));
        }
        let glb = read_member(&source, c"pet.glb", GLB_LIMIT)?;
        let id = Uuid::new_v4().to_string();
        let mut pending = self.pending.lock().unwrap();
        if generation != pending.generation {
            return Err(io::Error::new(io::ErrorKind::Interrupted, "模型窗口已关闭。"));
        }
        pending.draft = Some(Arc::new(Draft {
            id: id.clone(),
            name: name.to_owned(),
            manifest: manifest.clone(),
            glb,
        }));
        Ok(ModelPreview { id, manifest })
    }

    fn list(&self) -> io::Result<ModelIndex> {
        let index = OpenOptions::new()
            .read(true)
            .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
            .open(self.directory.join("index.json"));
        match index {
            Ok(file) if file.metadata()?.is_file() => {
                let mut index: ModelIndex = serde_json::from_reader(io::BufReader::new(file))?;
                index.selected = index
                    .selected
                    .filter(|id| index.models.iter().any(|model| model.id == *id));
                Ok(index)
            }
            Ok(_) => Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "模型库索引需要是普通文件。",
            )),
            Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(ModelIndex::default()),
            Err(error) => Err(error),
        }
    }

    fn installed_directory(&self, id: &str) -> io::Result<File> {
        if valid_model_id(id) && self.list()?.models.iter().any(|model| model.id == id) {
            return open_directory(&self.directory.join(id));
        }
        Err(model_not_found())
    }

    fn manifest(&self, id: &str, include_draft: bool) -> io::Result<String> {
        if include_draft {
            if let Some(draft) = self.draft(id) {
                return Ok(draft.manifest.clone());
            }
        }
        read_manifest(&self.installed_directory(id)?)
    }

    fn glb(&self, id: &str, include_draft: bool) -> io::Result<Vec<u8>> {
        if include_draft {
            if let Some(draft) = self.draft(id) {
                return Ok(draft.glb.clone());
            }
        }
        read_member(&self.installed_directory(id)?, c"pet.glb", GLB_LIMIT)
    }

    fn apply(
        &self,
        id: Option<&str>,
        notify: impl FnOnce(&Option<String>),
    ) -> io::Result<ModelIndex> {
        if id.is_some_and(|id| !valid_model_id(id)) {
            return Err(model_not_found());
        }
        DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(&self.directory)?;
        let directory = open_directory(&self.directory)?;
        let _lock = lock_index(&self.directory)?;
        let mut index = self.list()?;
        if index.selected.as_deref() == id {
            notify(&index.selected);
            return Ok(index);
        }

        let mut installed = None;
        if let Some(id) = id.filter(|id| !index.models.iter().any(|model| model.id == *id)) {
            let draft = self.draft(id).ok_or_else(model_not_found)?;
            let path = self.directory.join(id);
            DirBuilder::new().mode(0o700).create(&path)?;
            let copy = || -> io::Result<()> {
                write_new(&path.join("model.json"), draft.manifest.as_bytes())?;
                write_new(&path.join("pet.glb"), &draft.glb)?;
                open_directory(&path)?.sync_all()?;
                directory.sync_all()
            };
            if let Err(error) = copy() {
                let _ = fs::remove_dir_all(path);
                return Err(error);
            }
            index.models.push(ModelSummary {
                id: draft.id.clone(),
                name: draft.name.clone(),
            });
            installed = Some(path);
        }
        index.selected = id.map(str::to_owned);
        if let Err(error) = self.save_index(&index) {
            if let Some(path) = installed {
                let _ = fs::remove_dir_all(path);
            }
            return Err(error);
        }
        if installed.is_some() {
            self.discard(id.expect("an import has an identifier"));
        }
        notify(&index.selected);
        Ok(index)
    }

    fn save_index(&self, index: &ModelIndex) -> io::Result<()> {
        let bytes = serde_json::to_vec(index)?;
        let temporary = self.directory.join(format!(".{}.index.tmp", Uuid::new_v4()));
        let mut file = create_private_file(&temporary)?;
        // Readers can see the new model only after the whole updated index is committed.
        let persist = (|| {
            file.write_all(&bytes)?;
            file.sync_all()?;
            fs::rename(&temporary, self.directory.join("index.json"))
        })();
        if persist.is_err() {
            let _ = fs::remove_file(temporary);
        } else if let Err(error) = open_directory(&self.directory).and_then(|dir| dir.sync_all()) {
            eprintln!("Could not sync the model library directory: {error}");
        }
        persist
    }
}

fn valid_model_id(id: &str) -> bool {
    Uuid::parse_str(id).is_ok_and(|uuid| uuid.to_string() == id)
}

fn model_not_found() -> io::Error {
    io::Error::new(io::ErrorKind::NotFound, "找不到此桌宠模型。")
}

fn open_directory(path: &Path) -> io::Result<File> {
    OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_DIRECTORY | libc::O_NOFOLLOW)
        .open(path)
}

fn read_member(directory: &File, name: &CStr, limit: usize) -> io::Result<Vec<u8>> {
    // Resolve each fixed name relative to the open folder and reject symbolic links.
    let raw = unsafe {
        libc::openat(
            directory.as_raw_fd(),
            name.as_ptr(),
            libc::O_RDONLY | libc::O_CLOEXEC | libc::O_NOFOLLOW | libc::O_NONBLOCK,
        )
    };
    let label = name.to_string_lossy();
    if raw < 0 {
        let error = io::Error::last_os_error();
        return Err(io::Error::new(
            error.kind(),
            format!("无法打开 {label}（{error}）。"),
        ));
    }
    // openat returned a new descriptor that this File owns.
    let file = unsafe { File::from_raw_fd(raw) };
    let metadata = file.metadata()?;
    if !metadata.is_file() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            format!("{label} 需要是普通文件。"),
        ));
    }
    let too_large = || {
        let size = if limit >= 1024 * 1024 {
            format!("{} MiB", limit / (1024 * 1024))
        } else {
            format!("{} KiB", limit / 1024)
        };
        io::Error::new(io::ErrorKind::InvalidData, format!("{label} 超过 {size} 大小限制。"))
    };
    if metadata.len() > limit as u64 {
        return Err(too_large());
    }
    let mut bytes = Vec::with_capacity(metadata.len() as usize);
    file.take(limit as u64 + 1).read_to_end(&mut bytes)?;
    if bytes.len() > limit {
        return Err(too_large());
    }
    Ok(bytes)
}

fn read_manifest(directory: &File) -> io::Result<String> {
    String::from_utf8(read_member(directory, c"model.json", MANIFEST_LIMIT)?).map_err(|_| {
        io::Error::new(
            io::ErrorKind::InvalidData,
            "model.json 必须使用 UTF-8 编码。",
        )
    })
}

fn lock_index(directory: &Path) -> io::Result<File> {
    let file = OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .mode(0o600)
        .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
        .open(directory.join(".index.lock"))?;
    loop {
        // The advisory lock remains held until this File is dropped.
        if unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX) } == 0 {
            return Ok(file);
        }
        let error = io::Error::last_os_error();
        if error.kind() != io::ErrorKind::Interrupted {
            return Err(error);
        }
    }
}

fn create_private_file(path: &Path) -> io::Result<File> {
    OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(path)
}

fn write_new(path: &Path, bytes: &[u8]) -> io::Result<()> {
    let mut file = create_private_file(path)?;
    file.write_all(bytes)?;
    file.sync_all()
}

fn model_window(window: &WebviewWindow) -> Result<(), String> {
    (window.label() == LABEL)
        .then_some(())
        .ok_or_else(|| "桌宠模型窗口未打开。".into())
}

fn can_read(window: &WebviewWindow) -> Result<bool, String> {
    match window.label() {
        LABEL => Ok(true),
        PET_LABEL => Ok(false),
        _ => Err("当前窗口无法访问桌宠模型库。".into()),
    }
}

fn user_error(error: impl std::fmt::Display) -> String {
    error.to_string()
}

fn select_folder(
    window: &WebviewWindow,
    tx: async_runtime::Sender<Result<Option<PathBuf>, String>>,
) {
    let mtm = MainThreadMarker::new().expect("model picker must open on the main thread");
    let native_window = match window.ns_window() {
        // The model window owns this AppKit window and the borrow stays on the main thread.
        Ok(pointer) => unsafe { &*pointer.cast::<NSWindow>() },
        Err(error) => {
            let _ = tx.try_send(Err(user_error(error)));
            return;
        }
    };
    let panel = NSOpenPanel::openPanel(mtm);
    panel.setCanChooseDirectories(true);
    panel.setCanChooseFiles(false);
    panel.setAllowsMultipleSelection(false);
    panel.setResolvesAliases(false);
    panel.setTitle(Some(&NSString::from_str("选择桌宠模型包")));
    panel.setPrompt(Some(&NSString::from_str("选择文件夹")));
    panel.setMessage(Some(&NSString::from_str("选择包含 model.json 和 pet.glb 的文件夹。")));
    let presented_panel = panel.clone();
    let complete = RcBlock::new(move |response| {
        let _ = tx.try_send(selected_folder(&presented_panel, response));
    });
    panel.beginSheetModalForWindow_completionHandler(native_window, &complete);
}

fn selected_folder(panel: &NSOpenPanel, response: NSModalResponse) -> Result<Option<PathBuf>, String> {
    if response == NSModalResponseCancel {
        return Ok(None);
    }
    if response != NSModalResponseOK {
        return Err("无法打开模型文件夹选择器。".into());
    }
    let url = panel
        .URL()
        .filter(|url| url.isFileURL())
        .ok_or("无法打开所选文件夹。")?;
    // NSURL supplies a null-terminated native path which is copied before the URL is released.
    let path = unsafe { CStr::from_ptr(url.fileSystemRepresentation().as_ptr()) };
    Ok(Some(PathBuf::from(OsStr::from_bytes(path.to_bytes()))))
}

struct ActivePicker<'a>(&'a AtomicBool);

impl<'a> ActivePicker<'a> {
    fn begin(picking: &'a AtomicBool) -> Result<Self, String> {
        if picking.swap(true, Ordering::AcqRel) {
            return Err("模型文件夹选择器已打开。".into());
        }
        Ok(Self(picking))
    }
}

impl Drop for ActivePicker<'_> {
    fn drop(&mut self) {
        self.0.store(false, Ordering::Release);
    }
}

#[tauri::command]
pub fn model_library_list(
    window: WebviewWindow,
    library: State<'_, Arc<ModelLibrary>>,
) -> Result<ModelIndex, String> {
    can_read(&window)?;
    library.list().map_err(user_error)
}

#[tauri::command]
pub async fn model_library_pick(
    window: WebviewWindow,
    library: State<'_, Arc<ModelLibrary>>,
) -> Result<Option<ModelPreview>, String> {
    model_window(&window)?;
    let _picker = ActivePicker::begin(&library.picking)?;
    let generation = library.generation();
    let (tx, mut rx) = async_runtime::channel(1);
    let owner = window.clone();
    window
        .run_on_main_thread(move || select_folder(&owner, tx))
        .map_err(user_error)?;
    let Some(source) = rx.recv().await.ok_or("模型文件夹选择器已关闭。")?? else {
        return Ok(None);
    };
    stage_folder(library.inner().clone(), source, generation)
        .await
        .map(Some)
}

#[tauri::command]
pub async fn model_library_take_drop(
    window: WebviewWindow,
    library: State<'_, Arc<ModelLibrary>>,
    token: String,
) -> Result<ModelPreview, String> {
    model_window(&window)?;
    let _picker = ActivePicker::begin(&library.picking)?;
    let (source, generation) = library.take_drop(&token)?;
    stage_folder(library.inner().clone(), source, generation).await
}

async fn stage_folder(
    library: Arc<ModelLibrary>,
    source: PathBuf,
    generation: u64,
) -> Result<ModelPreview, String> {
    async_runtime::spawn_blocking(move || library.stage(&source, generation))
        .await
        .map_err(user_error)?
        .map_err(user_error)
}

#[tauri::command]
pub fn model_library_manifest(
    window: WebviewWindow,
    library: State<'_, Arc<ModelLibrary>>,
    id: String,
) -> Result<String, String> {
    let include_draft = can_read(&window)?;
    library.manifest(&id, include_draft).map_err(user_error)
}

#[tauri::command]
pub async fn model_library_glb(
    window: WebviewWindow,
    library: State<'_, Arc<ModelLibrary>>,
    id: String,
) -> Result<Response, String> {
    let include_draft = can_read(&window)?;
    let library = library.inner().clone();
    async_runtime::spawn_blocking(move || library.glb(&id, include_draft))
        .await
        .map_err(user_error)?
        .map(Response::new)
        .map_err(user_error)
}

#[tauri::command]
pub async fn model_library_apply(
    window: WebviewWindow,
    library: State<'_, Arc<ModelLibrary>>,
    id: Option<String>,
) -> Result<ModelIndex, String> {
    model_window(&window)?;
    let app = window.app_handle().clone();
    let library = library.inner().clone();
    async_runtime::spawn_blocking(move || {
        library.apply(id.as_deref(), |selection| {
            if let Err(error) = app.emit("model-selection-changed", selection) {
                eprintln!("Could not notify the pet of a model change: {error}");
            }
        })
    })
    .await
    .map_err(user_error)?
    .map_err(user_error)
}

#[tauri::command]
pub fn model_library_discard(
    window: WebviewWindow,
    library: State<'_, Arc<ModelLibrary>>,
    id: String,
) -> Result<(), String> {
    model_window(&window)?;
    library.discard(&id);
    Ok(())
}

pub fn show(app: &AppHandle) -> tauri::Result<()> {
    let mtm = MainThreadMarker::new().expect("model window must open on the main thread");
    NSApplication::sharedApplication(mtm).activate();
    if let Some(window) = app.get_webview_window(LABEL) {
        window.show()?;
        return window.set_focus();
    }
    let window =
        WebviewWindowBuilder::new(app, LABEL, WebviewUrl::App("index.html?models=1".into()))
            .title("桌宠模型")
            .inner_size(900.0, 630.0)
            .min_inner_size(440.0, 530.0)
            .center()
            .visible(false)
            .build()?;
    let library = app.state::<Arc<ModelLibrary>>().inner().clone();
    let app = app.clone();
    window.on_window_event(move |event| {
        let payload = match event {
            WindowEvent::DragDrop(DragDropEvent::Enter { .. }) => ModelDrag::Enter,
            WindowEvent::DragDrop(DragDropEvent::Leave) => ModelDrag::Leave,
            WindowEvent::DragDrop(DragDropEvent::Drop { paths, .. }) => {
                match library.register_drop(paths) {
                    Ok(token) => ModelDrag::Drop { token },
                    Err(message) => ModelDrag::Error { message },
                }
            }
            WindowEvent::Destroyed => {
                library.clear_pending();
                return;
            }
            _ => return,
        };
        if let Err(error) = app.emit_to(LABEL, DRAG_EVENT, payload) {
            eprintln!("Could not deliver the model window drag event: {error}");
        }
    });
    window.show()?;
    window.set_focus()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{
        fs,
        os::unix::fs::symlink,
        path::Path,
        sync::atomic::{AtomicU64, Ordering},
    };

    const PACKAGE: &str = r#"{"schemaVersion":1,"name":"测试机器人"}"#;
    const GLB: &[u8] = b"imported bytes";

    struct TestDirectory(std::path::PathBuf);

    impl TestDirectory {
        fn new() -> Self {
            static SERIAL: AtomicU64 = AtomicU64::new(0);
            let path = std::env::temp_dir().join(format!(
                "orange-cat-model-test-{}-{}",
                std::process::id(),
                SERIAL.fetch_add(1, Ordering::Relaxed)
            ));
            fs::create_dir(&path).unwrap();
            Self(path)
        }

        fn package(&self) -> std::path::PathBuf {
            let path = self.0.join("source");
            fs::create_dir(&path).unwrap();
            write_package(&path);
            path
        }
    }

    impl Drop for TestDirectory {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn write_package(path: &Path) {
        fs::write(path.join("model.json"), PACKAGE).unwrap();
        fs::write(path.join("pet.glb"), GLB).unwrap();
    }

    #[test]
    fn applying_a_preview_copies_the_staged_snapshot_and_persists_selection() {
        let directory = TestDirectory::new();
        let source = directory.package();
        let storage = directory.0.join("library");
        let library = ModelLibrary::new(storage.clone());
        assert_eq!(library.list().unwrap().selected, None);
        let draft = library.stage(&source, library.generation()).unwrap();
        assert_eq!(draft.manifest, PACKAGE);
        assert_eq!(library.glb(&draft.id, true).unwrap(), GLB);
        assert!(library.glb(&draft.id, false).is_err());
        assert!(library.list().unwrap().models.is_empty());

        fs::remove_dir_all(source).unwrap();
        let applied = library.apply(Some(&draft.id), |_| {}).unwrap();
        assert_eq!(applied.selected.as_deref(), Some(draft.id.as_str()));
        assert_eq!(applied.models[0].name, "测试机器人");

        let reopened = ModelLibrary::new(storage);
        assert_eq!(reopened.list().unwrap().selected, applied.selected);
        assert_eq!(reopened.manifest(&draft.id, false).unwrap(), PACKAGE);
        assert_eq!(reopened.glb(&draft.id, false).unwrap(), GLB);
        assert_eq!(reopened.apply(None, |_| {}).unwrap().selected, None);
        assert_eq!(reopened.list().unwrap().models.len(), 1);
        assert_eq!(
            reopened.apply(Some(&draft.id), |_| {}).unwrap().selected,
            applied.selected
        );
    }

    #[test]
    fn invalid_packages_cannot_replace_a_valid_preview() {
        let directory = TestDirectory::new();
        let source = directory.package();
        let library = ModelLibrary::new(directory.0.join("library"));
        let draft = library.stage(&source, library.generation()).unwrap();

        let manifest = source.join("model.json");
        fs::write(&manifest, r#"{"schemaVersion":2,"name":"测试机器人"}"#).unwrap();
        assert!(library.stage(&source, library.generation()).is_err());
        fs::write(&manifest, r#"{"schemaVersion":1,"name":"   "}"#).unwrap();
        assert!(library.stage(&source, library.generation()).is_err());
        fs::write(&manifest, " ".repeat(64 * 1024 + 1)).unwrap();
        assert!(library.stage(&source, library.generation()).is_err());

        write_package(&source);
        let glb = source.join("pet.glb");
        fs::OpenOptions::new()
            .write(true)
            .open(&glb)
            .unwrap()
            .set_len(25 * 1024 * 1024 + 1)
            .unwrap();
        assert!(library.stage(&source, library.generation()).is_err());
        fs::remove_file(&glb).unwrap();
        fs::write(directory.0.join("other.glb"), GLB).unwrap();
        symlink(directory.0.join("other.glb"), glb).unwrap();
        assert!(library.stage(&source, library.generation()).is_err());

        assert_eq!(library.glb(&draft.id, true).unwrap(), GLB);
        assert!(library.list().unwrap().models.is_empty());
    }

    #[test]
    fn discarding_never_removes_an_installed_model() {
        let directory = TestDirectory::new();
        let source = directory.package();
        let library = ModelLibrary::new(directory.0.join("library"));
        let installed = library.stage(&source, library.generation()).unwrap();
        library.apply(Some(&installed.id), |_| {}).unwrap();

        let draft = library.stage(&source, library.generation()).unwrap();
        assert_ne!(draft.id, installed.id);
        library.discard(&installed.id);
        assert_eq!(library.glb(&draft.id, true).unwrap(), GLB);
        library.discard(&draft.id);
        assert!(library.glb(&draft.id, true).is_err());
        assert!(library.apply(Some("../source"), |_| {}).is_err());
        assert_eq!(library.list().unwrap().selected, Some(installed.id.clone()));
        assert_eq!(library.glb(&installed.id, false).unwrap(), GLB);
    }

    #[test]
    fn a_new_preview_replaces_the_old_one_and_closing_rejects_in_flight_staging() {
        let directory = TestDirectory::new();
        let source = directory.package();
        let library = ModelLibrary::new(directory.0.join("library"));
        let generation = library.generation();
        let first = library.stage(&source, generation).unwrap();
        let second = library.stage(&source, generation).unwrap();
        assert!(library.glb(&first.id, true).is_err());
        assert_eq!(library.glb(&second.id, true).unwrap(), GLB);

        library.clear_pending();
        assert!(library.glb(&second.id, true).is_err());
        assert!(library.stage(&source, generation).is_err());
        assert!(library.stage(&source, library.generation()).is_ok());
    }

    #[test]
    fn only_the_latest_drop_can_be_consumed_once_and_closing_invalidates_it() {
        let directory = TestDirectory::new();
        let source = directory.package();
        let library = ModelLibrary::new(directory.0.join("library"));
        let draft = library.stage(&source, library.generation()).unwrap();

        assert!(library.register_drop(&[source.clone(), source.clone()]).is_err());
        let older = library.register_drop(std::slice::from_ref(&source)).unwrap();
        let new = library.register_drop(std::slice::from_ref(&source)).unwrap();
        assert!(library.take_drop(&older).is_err());
        assert_eq!(library.glb(&draft.id, true).unwrap(), GLB);
        let (dropped, generation) = library.take_drop(&new).unwrap();
        assert_eq!(dropped, source);
        assert!(library.take_drop(&new).is_err());

        let closing = library.register_drop(std::slice::from_ref(&source)).unwrap();
        library.clear_pending();
        assert!(library.take_drop(&closing).is_err());
        assert!(library.stage(&dropped, generation).is_err());
    }

    #[test]
    fn separate_library_handles_preserve_both_concurrent_imports() {
        let directory = TestDirectory::new();
        let source = directory.package();
        let storage = directory.0.join("library");
        let first = ModelLibrary::new(storage.clone());
        let second = ModelLibrary::new(storage.clone());
        let left = first.stage(&source, first.generation()).unwrap();
        let right = second.stage(&source, second.generation()).unwrap();
        let start = std::sync::Barrier::new(2);

        std::thread::scope(|scope| {
            scope.spawn(|| {
                start.wait();
                first.apply(Some(&left.id), |_| {}).unwrap();
            });
            scope.spawn(|| {
                start.wait();
                second.apply(Some(&right.id), |_| {}).unwrap();
            });
        });

        let reopened = ModelLibrary::new(storage);
        assert_eq!(reopened.list().unwrap().models.len(), 2);
        assert_eq!(reopened.glb(&left.id, false).unwrap(), GLB);
        assert_eq!(reopened.glb(&right.id, false).unwrap(), GLB);
    }
}
