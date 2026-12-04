/* light / dark before first paint (no flash). Light is the default, like mohammadfazilmaniya.com */
try { var t = localStorage.getItem("mfm-admin-theme"); if (t === "dark" || t === "light") document.documentElement.setAttribute("data-theme", t); } catch (e) {}
try { document.querySelector('meta[name="theme-color"]').setAttribute("content", document.documentElement.getAttribute("data-theme") === "dark" ? "#0D1310" : "#F7F7F2"); } catch (e) {}
