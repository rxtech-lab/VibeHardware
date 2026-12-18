# Vision Pro

Run the VibeHardwareVision scheme on visionOS 26 or later. The volume supports moving, scaling and inspecting the assembly.

Choose **Room** from **Move** or **Try It** to use the model outside the window. Switch between the two modes in Room without losing the model’s position.

- In **Move**, look at the model, pinch and drag, then release to leave it there. Use both hands to resize and rotate it. For a desk, choose **Actual Size** and align the model manually with the surface.
- In **Try It**, look at a button or key and pinch to press it. Keep pinching to hold it down. Release to let go. Try pressing the button on the Pico Button Light design to light the LED. Switch back to **Move** to reposition the model.

**Recenter** brings the model back to the window’s location while keeping Room open. **Done** restores the original window view. Room placement lasts for the current session.

Choose **Move → Hold** to bring the assembled hardware into reach at its designed size in mixed reality. Grant hand tracking, reach to an edge and close your fingers or pinch. Turn your wrist to rotate the hardware. Open your grip to leave it in place. Use your free index finger to press a switch. **Recenter** brings the hardware back into reach. **Done** returns to the volume.

The bar above the model shows the design name and call controls. Use the lower bar to switch between **Move**, **Try It** and **Parts**. Choose **…** for **Actual Size**, **Reset View** or **How to Use**. In **Try It**, hold a key to see its name. On audio designs, the speaker button opens **Test Audio** when there’s no call in progress. In **Parts**, use the list button to browse parts and the sliders button to separate layers or show the cover.

## Pair with Mac

1. Connect both devices to the same network. On the Mac, choose **Connect Device → Vision Pro** and keep the marker visible.
2. On Vision Pro, choose **Designs → Pair with Mac**. Allow local network access and world sensing. Move the mint frame over the marker. Keep the whole marker in view and avoid glare.
3. Check that the same ten characters appear on both devices before choosing **Codes Match · Connect** on the Mac. If they differ, decline the request and scan a fresh marker.

This works specifically with the Vision Pro marker. The iPhone QR contains a different payload. The headset builds ARKit reference images from ephemeral public keys advertised by nearby Macs. It uses real-time image tracking without access to camera frames. Each connection request uses a new CryptoKit HPKE exchange to derive separate listener, TLS and comparison values. Only Mac approval starts the authenticated design listener for that request. Create new designs on the Mac.

## Call Codex

1. Install and sign in to Codex in VibeHardware Settings on the Mac. Pair your headset with the Mac running a version that supports Vision Pro calls.
2. Choose **Call Codex → Start Call** in the workspace or while holding the hardware. Allow microphone access on the headset.
3. Ask about the current design or describe a change. Existing projects show a **Review Changes** sheet with **Apply** and **Decline**. Draft previews update live.
4. Use the microphone button to mute or unmute. End the call on the headset or in **Manage Connection** on the Mac. Ending the call leaves the design paired. To disconnect, open the Mac menu beside the design name and choose **Disconnect from Mac**.

The headset handles WebRTC audio. The Mac negotiates the session with Codex and supplies design state. The headset sends no camera or passthrough images. Audio testing is unavailable during a call. Backgrounding the app or losing the connection ends the call.

Vision Pro needs its own internet connection for voice, even when the design is syncing over the local network. If Codex answers but the audio connection stalls for 15 seconds, the headset makes one fresh attempt. **Cancel** stops both attempts. If the alert mentions the microphone or speaker, check the headset’s audio route and keep the error code for troubleshooting.

## Headset checks

For voice, verify that denying microphone access shows **Open Settings** after the call sheet closes. With access granted, check for a spoken reply and captions. To test recovery, keep local pairing available while blocking the headset’s internet access, then restore it during the retry. Repeat with **Cancel** and verify the microphone stays off and the design stays paired.

Verify pairing with two nearby Macs, marker rotation and glare, timeout, denied access, mismatched codes and a live Mac preview. Verify both hands, grip rotation, loss of tracking during a press and app suspension. In Room, check local and paired button presses after moving the model beyond the window. Switch to Move or exit Room mid-press and check that the control releases. The simulator can run geometry and input tests without providing live tracking data.
