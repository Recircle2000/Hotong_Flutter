import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {

}

/// 앱의 최상위 화면. Main.storyboard에서 사용한다.
class MainFlutterViewController: FlutterViewController {
  // iPhone Duo를 접으면 상태바가 화면 옆에 세로로 놓여 앱바와 카드를 가린다.
  // 세로 막대를 쓰지 않도록 해 다른 iPhone처럼 위쪽에 가로로 표시한다.
  @available(iOS 27.1, *)
  override var preferredVerticalBarBehavior: UIVerticalBarBehavior {
    .disabled
  }

  private var statusBarSpaceChannel: FlutterMethodChannel?
  private var statusBarLeadingSpace: CGFloat = 0

  override func viewDidLoad() {
    super.viewDidLoad()
    let channel = FlutterMethodChannel(
      name: "hsro/ios_status_bar_space",
      binaryMessenger: binaryMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "get" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(Double(self?.statusBarLeadingSpace ?? 0))
    }
    statusBarSpaceChannel = channel
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    let space = measureStatusBarLeadingSpace()
    guard space != statusBarLeadingSpace else { return }
    statusBarLeadingSpace = space
    statusBarSpaceChannel?.invokeMethod("changed", arguments: Double(space))
  }

  /// 상태바가 화면 오른쪽 위 모서리에만 있을 때 그 왼쪽의 빈 폭. 아니면 0.
  private func measureStatusBarLeadingSpace() -> CGFloat {
    guard #available(iOS 27.1, *) else { return 0 }
    let top = view.safeAreaInsets.top
    // 상태바 줄에 걸친 영역만 본다. 카메라 구멍도 여기에 포함된다.
    let occluded = view.reservedRegions(kind: .occlusion)
      .map(\.frame)
      .filter { $0.minY < top }
    let isInTrailingCorner = occluded.contains {
      $0.minY <= 0 && $0.minX > 0 && abs($0.maxX - view.bounds.width) < 1
    }
    guard isInTrailingCorner else { return 0 }
    return occluded.map(\.minX).min() ?? 0
  }
}
