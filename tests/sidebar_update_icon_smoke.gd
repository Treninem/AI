extends SceneTree
const Layout=preload("res://scripts/trenvoq_desktop_layout.gd")
class OfferFixture extends Node:
    signal update_offer_changed
    signal sidebar_update_busy_changed(busy: bool)
    var latest_info := {"version":"1.5.1.3"}
    func has_sidebar_update_offer() -> bool:
        return true
    func is_sidebar_update_busy() -> bool:
        return false
func _initialize() -> void:
    call_deferred("_run")
func _run() -> void:
    var main := Control.new()
    var updater := OfferFixture.new()
    var button := Layout._make_update_button(main,updater,"IconProof",Vector2(32,32))
    root.add_child(main)
    root.add_child(updater)
    main.add_child(button)
    await process_frame
    assert(button.visible and not button.disabled)
    assert(button.icon != null and button.icon.resource_path.ends_with("sidebar_update_download.svg"))
    assert(button.tooltip_text.contains("1.5.1.3"))
    assert(button.get_theme_stylebox("normal") is StyleBoxEmpty)
    var svg := FileAccess.get_file_as_string("res://assets/ui/trenvoq_kit/sidebar_update_download.svg")
    for n in [20,32,64,128]:
        var img := Image.new()
        assert(img.load_svg_from_string(svg,float(n)/64.0)==OK)
        assert(img.get_width()==n and img.get_height()==n)
        assert(img.get_pixel(0,0).a==0.0)
        assert(img.get_pixel(n/2,int(n*0.37)).a>0.5)
        assert(img.get_pixel(n/2,int(n*0.75)).a>0.5)
    main.free()
    updater.free()
    print("TRENVOQ_WINDOWS_DOWNLOAD_ICON_BUTTON_OK")
    quit()
