//! The service-manager glue: status, and the controls we listen to (stop, shutdown, session changes, power).

use crate::worker::{Signal, Worker};
use std::ffi::OsString;
use std::sync::mpsc;
use std::time::Duration;
use windows_service::service::{
    PowerEventParam, ServiceControl, ServiceControlAccept, ServiceExitCode, ServiceState, ServiceStatus, ServiceType, SessionChangeReason,
};
use windows_service::service_control_handler::{self, ServiceControlHandlerResult};
use windows_service::{define_windows_service, service_dispatcher};

define_windows_service!(ffi_service_main, service_main);

pub fn start() -> windows_service::Result<()> {
    service_dispatcher::start(raqeeb_win::SERVICE_NAME, ffi_service_main)
}

fn status(state: ServiceState, accept: ServiceControlAccept, wait: u64) -> ServiceStatus {
    ServiceStatus {
        service_type: ServiceType::OWN_PROCESS,
        current_state: state,
        controls_accepted: accept,
        exit_code: ServiceExitCode::Win32(0),
        checkpoint: 0,
        wait_hint: Duration::from_secs(wait),
        process_id: None,
    }
}

fn service_main(_args: Vec<OsString>) {
    let (tx, rx) = mpsc::channel::<Signal>();
    let handler = move |control: ServiceControl| -> ServiceControlHandlerResult {
        let signal = match control {
            ServiceControl::Interrogate => return ServiceControlHandlerResult::NoError,
            ServiceControl::Stop => Signal::Stop,
            ServiceControl::Preshutdown | ServiceControl::Shutdown => Signal::Shutdown,
            ServiceControl::SessionChange(p) => {
                let what = match p.reason {
                    SessionChangeReason::SessionLogon => "logon",
                    SessionChangeReason::SessionLogoff => "logoff",
                    SessionChangeReason::ConsoleConnect => "console_connect",
                    SessionChangeReason::ConsoleDisconnect => "console_disconnect",
                    SessionChangeReason::RemoteConnect => "remote_connect",
                    SessionChangeReason::RemoteDisconnect => "remote_disconnect",
                    // lock / unlock come from the collector, which sees the desktop itself
                    _ => return ServiceControlHandlerResult::NoError,
                };
                Signal::Session(what, p.notification.session_id)
            }
            ServiceControl::PowerEvent(p) => match p {
                PowerEventParam::Suspend => Signal::Power("sleep"),
                PowerEventParam::ResumeAutomatic | PowerEventParam::ResumeSuspend => Signal::Power("resume"),
                _ => return ServiceControlHandlerResult::NoError,
            },
            _ => return ServiceControlHandlerResult::NotImplemented,
        };
        let _ = tx.send(signal);
        ServiceControlHandlerResult::NoError
    };
    let handle = match service_control_handler::register(raqeeb_win::SERVICE_NAME, handler) {
        Ok(h) => h,
        Err(e) => {
            log::error!("register control handler: {e}");
            return;
        }
    };
    let accept = ServiceControlAccept::STOP
        | ServiceControlAccept::SHUTDOWN
        | ServiceControlAccept::SESSION_CHANGE
        | ServiceControlAccept::POWER_EVENT;
    let _ = handle.set_service_status(status(ServiceState::Running, accept, 0));
    Worker::new().run(rx);
    let _ = handle.set_service_status(status(ServiceState::Stopped, ServiceControlAccept::empty(), 0));
}
