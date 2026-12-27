fn main() {
    // the icon and the administrator manifest go inside the exe
    embed_resource::compile("nox.rc", embed_resource::NONE).manifest_required().unwrap();
}
