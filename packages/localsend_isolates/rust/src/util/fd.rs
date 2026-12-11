/// Platform descriptor type used by the transfer target.
#[cfg(any(target_os = "android", target_env = "ohos"))]
pub(crate) type OwnedFd = std::os::fd::OwnedFd;

/// Placeholder used only to keep cross-platform function signatures simple.
/// Descriptor input is rejected before this value can reach a transfer.
#[cfg(not(any(target_os = "android", target_env = "ohos")))]
pub(crate) type OwnedFd = i32;

/// Takes ownership of a descriptor returned by the platform bridge.
///
/// Flutter method channels pass a plain integer; after this call the caller
/// must not close it again. Keeping the [`OwnedFd`] inside the transfer target
/// ensures it is also closed when an early error prevents the core writer from
/// taking it over.
#[cfg(any(target_os = "android", target_env = "ohos"))]
pub(crate) fn owned_fd(fd: i32) -> std::io::Result<OwnedFd> {
    use std::os::fd::FromRawFd;

    if fd < 0 {
        return Err(std::io::Error::new(
            std::io::ErrorKind::InvalidInput,
            "File descriptor must be non-negative",
        ));
    }

    // SAFETY: the descriptor was opened by the native bridge and ownership was
    // explicitly transferred through the method-channel contract. This function
    // is called exactly once for each returned descriptor.
    Ok(unsafe { std::os::fd::OwnedFd::from_raw_fd(fd) })
}

#[cfg(not(any(target_os = "android", target_env = "ohos")))]
pub(crate) fn owned_fd(_fd: i32) -> std::io::Result<OwnedFd> {
    Err(std::io::Error::new(
        std::io::ErrorKind::Unsupported,
        "File descriptors are only supported on Android/OHOS",
    ))
}
