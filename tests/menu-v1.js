var tools = menuTree.list.findIndex(function (item) {
    return item.tab.some(function (tab) { return tab.url === "Main_Analysis_Content.asp"; });
});
if (tools !== -1) {
    menuTree.list.splice(tools + 1, 0, {menuName: "Tailscale", index: "menu_Tailscale",
        tab: [{url: "/user/Tailscale_Merlin.asp", tabName: "Tailscale"}]});
    var dots = document.createElement("style");
    dots.textContent = ".menu_Tailscale:before{content:'';display:block;position:relative;top:15px;left:15px;width:6px;height:6px;border-radius:50%;background:#fff;box-shadow:-9px 0 #fff,9px 0 #fff,0 9px #fff,-9px -9px #ffffff66,0 -9px #ffffff66,9px -9px #ffffff66,-9px 9px #ffffff66,9px 9px #ffffff66}";
    document.head.appendChild(dots);
}
