use objc2::rc::Retained;
use objc2::runtime::NSObject;
use objc2::{extern_class, msg_send, ClassType};
use objc2_foundation::NSString;

#[link(name = "ServiceManagement", kind = "framework")]
extern "C" {}

extern_class!(
    #[unsafe(super(NSObject))]
    struct SMAppService;
);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Status {
    NotRegistered,
    Enabled,
    RequiresApproval,
    Unavailable,
}

impl Status {
    fn read(service: &SMAppService) -> Self {
        // SMAppServiceStatus is backed by NSInteger.
        let native: isize = unsafe { msg_send![service, status] };
        Self::from_native(native)
    }

    fn from_native(native: isize) -> Self {
        match native {
            // Some macOS versions report NotFound for an app with no login registration yet.
            0 | 3 => Self::NotRegistered,
            1 => Self::Enabled,
            2 => Self::RequiresApproval,
            _ => Self::Unavailable,
        }
    }

    fn satisfies(self, enabled: bool) -> bool {
        match self {
            Self::NotRegistered => !enabled,
            Self::Enabled | Self::RequiresApproval => enabled,
            Self::Unavailable => false,
        }
    }
}

fn main_service() -> Retained<SMAppService> {
    // The deployment target is macOS 14. SMAppService and its main app service start at macOS 13.
    unsafe { msg_send![SMAppService::class(), mainAppService] }
}

fn is_bundled() -> bool {
    std::env::current_exe().ok().is_some_and(|executable| {
        let mut parents = executable.ancestors().skip(1);
        parents.next().and_then(|path| path.file_name()).is_some_and(|name| name == "MacOS")
            && parents.next().and_then(|path| path.file_name()).is_some_and(|name| name == "Contents")
            && parents.next().and_then(|path| path.extension()).is_some_and(|ext| ext == "app")
    })
}

pub fn status() -> Status {
    if is_bundled() { Status::read(&main_service()) } else { Status::Unavailable }
}

pub fn set_enabled(enabled: bool) -> Result<Status, String> {
    if !is_bundled() {
        return Err("登录启动不可用，请从打包后的橘猫桌宠.app 打开。".to_owned());
    }
    let service = main_service();
    let previous = Status::read(&service);
    if previous.satisfies(enabled) {
        return Ok(previous);
    }
    if previous == Status::Unavailable {
        return Err("登录启动不可用，请从打包后的橘猫桌宠.app 打开。".to_owned());
    }

    // Both methods return BOOL and fill the NSError out parameter on failure.
    let result: Result<(), Retained<NSObject>> = unsafe {
        if enabled {
            msg_send![&*service, registerAndReturnError: _]
        } else {
            msg_send![&*service, unregisterAndReturnError: _]
        }
    };
    let current = Status::read(&service);
    if current.satisfies(enabled) {
        return Ok(current);
    }
    result.map(|()| current).map_err(|error| {
        let detail: Retained<NSString> = unsafe { msg_send![&*error, localizedDescription] };
        detail.to_string()
    })
}

pub fn open_settings() {
    unsafe {
        let _: () = msg_send![SMAppService::class(), openSystemSettingsLoginItems];
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn treats_pending_approval_as_registered_but_still_allows_unregistering() {
        assert!(Status::RequiresApproval.satisfies(true));
        assert!(!Status::RequiresApproval.satisfies(false));
    }

    #[test]
    fn missing_registration_allows_the_first_enable() {
        let status = Status::from_native(3);
        assert_eq!(status, Status::NotRegistered);
        assert!(!status.satisfies(true));
        assert!(status.satisfies(false));
    }

    #[test]
    fn unavailable_services_never_count_as_configured() {
        assert!(!Status::Unavailable.satisfies(true));
        assert!(!Status::Unavailable.satisfies(false));
    }
}
