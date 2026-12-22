/// vrlizate_scene — flutter_scene (Flutter GPU) adapter for the vrlizate
/// VR engine.
///
/// Optional module: the vrlizate core stays renderer-agnostic. Add this
/// package when you want PBR 3D scenes (glTF and image-based lighting)
/// rendered stereoscopically with vrlizate head tracking and gaze input.
///
/// Requires a Flutter GPU / flutter_scene compatible runtime. See the package
/// README for platform setup, profiling guidance, and rendering limitations.
library;

export 'domain/models/vr_acoustic_sonar_echo.dart';
export 'domain/models/vr_detected_spatial_object.dart';
export 'domain/models/vr_device_sensor_pair_profile.dart';
export 'domain/models/vr_environmental_hardware_sample.dart';
export 'domain/models/vr_guardian_proximity_state.dart';
export 'domain/models/vr_rf_radio_beacon_sample.dart';
export 'domain/models/vr_spatial_capture_resource_snapshot.dart';
export 'domain/models/vr_spatial_contour_segment.dart';
export 'domain/models/vr_spatial_sonar_pulse.dart';
export 'domain/models/vr_synthetic_lidar_point.dart';
export 'domain/services/vr_depth_color_palette.dart';
export 'domain/services/vr_multi_camera_space_mapper.dart';
export 'domain/services/vr_physical_guardian_service.dart';
export 'domain/services/vr_room_boundary_guardian.dart';
export 'domain/services/vr_scene_transition_controller.dart';
export 'domain/services/vr_spatial_capture_scheduler.dart';
export 'domain/services/vr_spatial_surface_snap.dart';
export 'domain/services/vr_spatial_window_manager.dart';
export 'domain/services/vr_synthetic_lidar_scanner.dart';
export 'src/avatar/vr_avatar_face_texture.dart';
export 'src/avatar/vr_avatar_node.dart';
export 'src/avatar/vr_parametric_head_mesh.dart';
export 'src/avatar/vr_peer_avatar_stage.dart';
export 'src/animation/vr_actor_animation.dart';
export 'src/animation/vr_exploded_scene_rig.dart';
export 'src/animation/vr_limb_kinematics.dart';
export 'src/assets/vr_glb_template_cache.dart';
export 'src/quality_preset.dart';
export 'ui/vr_hand_hold_visual_state.dart';
export 'ui/vr_hand_widget_pinch_dispatcher.dart';
export 'ui/vr_mixed_reality_hands_and_paint_overlay.dart';
export 'ui/vr_spatial_passthrough_overlay.dart';
export 'ui/vr_spatial_wireframe_painter.dart';
export 'utils/constants/vr_scene_constants.dart';
export 'utils/constants/vr_scene_translation_constants.dart';
export 'utils/enums/vr_guardian_alert_level.dart';
export 'utils/enums/vr_lighting_preset.dart';
export 'utils/enums/vr_passthrough_mode.dart';
export 'utils/enums/vr_scene_transition_style.dart';
export 'utils/enums/vr_sensing_modality.dart';
export 'utils/enums/vr_spatial_capture_power_mode.dart';
export 'utils/enums/vr_spatial_object_category.dart';
export 'src/vr_device_performance.dart';
export 'src/vr_frame_metrics.dart';
export 'src/vr_headset_profile.dart';
export 'src/vr_lens_warp_post_process.dart';
export 'src/vr_sgsr_upscale_post_process.dart';
export 'src/vr_stereo_composite_post_process.dart';
export 'src/vr_graphics_comfort_settings.dart';
export 'src/vr_stereo_safe_viewport_frame.dart';
export 'src/vr_fixed_foveation.dart';
export 'src/vr_predictive_motion_culler.dart';
export 'src/stereo_head_rig.dart';
export 'src/stereo_hud_overlay.dart';
export 'src/vr_demo_exit_overlay.dart';
export 'src/vr_spatial_tracking.dart';
export 'src/vr_hand_camera_projection.dart';
export 'ui/vr_hand_menu_cursor_overlay.dart' show VrHandMenuCursorOverlay;
export 'src/vr_hand_laser.dart' show VrHandLaserController, VrHandLaserScope, VrHandLaserStatus;
export 'src/vr_hand_pinch_grab_controller.dart';
export 'src/vr_stick_look.dart';
export 'src/vr_viewer_profile.dart';
export 'src/vr_world_panel_passthrough.dart' show VrWorldPanelPassthrough;
export 'src/vr_gpu_resource_gate.dart';
export 'src/stereo_scene_view.dart';
export 'src/vr_scene_input_controller.dart' show VrScenePlanarNavigation;
export 'src/retained_scene_adapter.dart';
export 'src/retained_desktop_input.dart';
export 'src/retained_demo_scene_view.dart';
export 'src/lathe_geometry.dart';
export 'src/vr_architecture_geometry.dart';
export 'src/vr_spatial_photo_mesh_builder.dart';
export 'src/vr_sculpted_geometry.dart';
export 'src/vr_mesh_tangents.dart';
export 'src/vr_scene_mesh_batch.dart';
export 'src/vr_pbr_definitions.dart';
export 'src/vr_scene_material_cache.dart';
export 'src/vr_contact_shadow.dart';
export 'src/vr_directional_shadows.dart';
export 'src/vr_glow.dart';
export 'src/vr_particles.dart';
export 'src/vr_sky.dart';
export 'src/vr_atmospheric_fog.dart';
export 'src/vr_water_surface.dart';
export 'src/vr_texture_budget.dart';
export 'src/vr_ktx2_texture.dart';
export 'src/vr_vertex_ao.dart';
export 'src/pbr_texture_synth.dart';
export 'src/pbr_world_textures.dart';
export 'src/vr_natural_biome.dart';
export 'src/pbr_texture_library.dart';
export 'src/vr_look.dart';
export 'src/vr_spatial_audio.dart';
export 'src/vr_thermal_governor.dart';
export 'src/vr_scene_sint_scope.dart';
export 'src/vr_world_navigation_scope.dart';
export 'src/vr_world_panel_host.dart';
export 'src/vr_input_session_scope.dart';
export 'src/vr_controller_feedback.dart';
export 'src/vr_controller_feedback_visuals.dart';
export 'src/vr_zenith_recenter.dart';
export 'src/streaming/vr_scene_region.dart';
export 'src/streaming/vr_distance_band.dart';
export 'src/openxr/vr_gpu_external_render_target.dart';
export 'src/openxr/vr_openxr_swapchain_bridge.dart';
export 'src/openxr/vr_openxr_native_bridge.dart';
export 'src/openxr/vr_decoupled_render_loop.dart';
export 'src/openxr/vr_spatial_ui_quad_layer.dart';
export 'package:vrlizate/core/input/vr_vmudra_engine.dart';
export 'package:vrlizate/vrlizate.dart'
    show
        ControllerHand,
        VrInputArbiter,
        VrInputEvent,
        VrInputListener,
        VrInputPriority,
        VrInputSource,
        VrInputType,
        VrInputDriver,
        VrInputSink,
        VrGamepadDriver,
        VrGamepadButton,
        VrGamepadStick,
        VrCompactMudraSample,
        VrSmallestThreeQuaternion,
        VrCompactGamepadFrame,
        VrCompactGamepadCodec,
        VrPinchFinger,
        VrPinchGestureKind,
        VrHandLandmarks21,
        VrPinchEvent,
        VrPinchTapAndTypeDetector,
        VrPinchTypeWordDecoder,
        VrHandPosture,
        VrHandGestureSnapshot,
        VrHandLandmarks21GestureExt,
        VrSwimPhase,
        VrSwimLocomotionUpdate,
        VrHandSwimLocomotionDetector;

export 'package:vrlizate_mudras/vrlizate_mudras.dart';

// 3D widgets live in their own module; re-exported here so existing
// vrlizate_scene consumers (demos) keep working with a single import.
export 'package:vrlizate_widgets/vrlizate_widgets.dart'
    show
        VrControl,
        VrControlRegistry,
        VrButton3D,
        VrToggle3D,
        VrDropdown3D,
        VrPanel3D,
        VrWidget,
        VrStatelessWidget,
        VrStatefulWidget,
        VrWidgetState,
        VrSpatial,
        VrDragController,
        VrSlider3D,
        VrSegmentedControl3D,
        VrProgressBar3D,
        VrStepper3D,
        VrTextBitmap,
        VrTextRaster,
        VrTextLabel,
        VrWorldPose,
        VrWorldAction,
        VrWorldActionPanel3D,
        VrWidgetSurface3D,
        VrWorldTextSpec,
        VrWorldTextNodeBuilder,
        VrWordsphereConstants,
        VrWordspherePlane,
        VrWordsphereSessionController,
        VrRow3D,
        VrColumn3D,
        VrGrid3D,
        VrCard3D,
        VrChip3D,
        VrDialog3D,
        VrIconButton3D,
        VrListTile3D,
        VrSwitch3D,
        VrPlacementMode,
        VrWidgetConstants,
        VrBeveledBoxArrays,
        VrBeveledBoxGeometry,
        controlMaterial,
        VrControlMeshBuilder;
