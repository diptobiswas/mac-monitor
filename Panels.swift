import AppKit

struct Placement {
    let frame:R
    init(usable:R, anchor:NSPoint, height:CGFloat) {
        // During a login or pinned launch AppKit can supply an unplaced
        // status item at (0,0). Never anchor a dashboard below the menu bar.
        let y = anchor.y < usable.maxY-48 ? usable.maxY : anchor.y
        let w=Surface.width,top=min(y-5,usable.maxY-3)
        let x=max(usable.minX+4,min(anchor.x-w/2,usable.maxX-w-4))
        let h=min(height,max(120,top-usable.minY-5))
        frame=R(x:floor(x),y:floor(top-h),width:w,height:h)
    }
}

final class Panel:NSPanel {
    let surface=Surface()
    let scroll=NSScrollView()
    private let glass=NSGlassEffectView()
    override var canBecomeKey:Bool {true}
    init() {
        super.init(contentRect:surface.bounds,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:true)
        title="Mac Monitor"
        isOpaque=false; backgroundColor = .clear;hasShadow=true
        level = .popUpMenu; hidesOnDeactivate=false
        collectionBehavior=[.transient,.moveToActiveSpace,.fullScreenAuxiliary,.ignoresCycle]
        isReleasedWhenClosed=false; acceptsMouseMovedEvents=true
        animationBehavior = .none
        scroll.drawsBackground=false; scroll.borderType = .noBorder
        scroll.scrollerStyle = .overlay;scroll.hasVerticalScroller=true;scroll.autohidesScrollers=true
        scroll.documentView=surface
        glass.style = .regular
        glass.cornerRadius=24
        glass.contentView=scroll
        contentView=glass
    }
    func place(_ r:R,_ height:CGFloat,reset:Bool) {
        if frame != r { setFrame(r,display:false) }
        if surface.frame.height != height {surface.setFrameSize(NSSize(width:r.width,height:height))}
        if reset {surface.scroll(.zero);surface.hover=CGPoint(x:-1,y:-1);surface.frozen=nil}
    }
}
