// Optional art exporter for the checked-in preview. The app loads only pet.json and pet.png.
// npm install --prefix .build/LittleQing --ignore-scripts sharp@0.35.3
// NODE_PATH="$PWD/.build/LittleQing/node_modules" node Scripts/make-little-qing.cjs
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const sharp = require('sharp');
const { execFileSync } = require('node:child_process');
const root = path.resolve(__dirname, '..');
const output = path.join(root, 'Resources/Pets/LittleQing');
const source = fs.readFileSync(path.join(root, 'Docs/LittleQing.html'), 'utf8');
const art = source.match(/<defs>[\s\S]*?<\/defs>/)[0];
const script = source.match(/<script>\s*([\s\S]*?)\s*const byId/)[1];
const attrs = new Map();
const window = {};
// Only evaluate the repository's own pose function during asset generation, never imported packs.
vm.runInNewContext(script, {
    window, document: {
        getElementById(id) {
            if (!attrs.has(id)) attrs.set(id, {});
            return { setAttribute(key, val) { attrs.get(id)[key] = val; } };
        }
    }
}, {timeout: 1000});

const fps = 12, width = 212, height = 188, columns = 12;
const list = (offset, size) => Array.from({length: size}, (_, i) => offset + i);
const idle = list(0, fps * 6);
const tap = list(idle.length, fps);
const frames = [...idle, ...tap];

function svgForFrame(index) {
    const tapped = index >= idle.length;
    // Skip the first neutral pose for a tap so the reaction starts immediately.
    const time = (tapped ? index - idle.length + 1 : index) / fps;
    window.pose(time, time, tapped);
    const defs = art.replace(/id="([^"]+)"/g, (id, name) => {
        const properties = Object.entries(attrs.get(name) || {});
        return id + properties.map(([key, value]) => ' ' + key + '="' + value + '"').join('');
    });
    const svg = '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="848" height="752" viewBox="0 0 400 356">' +
        defs + '<use href="#pet"/></svg>';
    return Buffer.from(svg.replaceAll(' href=', ' xlink:href='));
}

async function exportPet() {
    const cells = [];
    const rows = Math.ceil(frames.length / columns);
    if (rows * columns * width * height > 4194304) throw Error('Sprite sheet exceeds the pet loader limit');
    for (const index of frames) {
        const input = await sharp(svgForFrame(index)).resize(width, height).ensureAlpha().png().toBuffer();
        cells.push({ input, left: (index % columns) * width, top: Math.floor(index / columns) * height });
    }
    const sheet = await sharp({
        create: { width: width * columns, height: height * rows, channels: 4, background: '#00000000' }
    }).composite(cells).png({compressionLevel: 9, adaptiveFiltering: true}).toBuffer();
    const manifest = {
        version: 1, name: '小青', frameWidth: width, frameHeight: height, fps,
        states: {idle, tap, sleep: [56], wake: [56, 57, 58, 59, 60, 61, 62, 63], receive: tap, point: list(1, 11)},
        greetings: ['嘶嘶，今天也陪着你。', '我盘一会儿，你也歇一会儿吧。', '伸个懒腰，喝口水。']
    };
    fs.mkdirSync(output, {recursive:true});
    fs.writeFileSync(path.join(output, 'pet.json'), JSON.stringify(manifest, null, 2) + '\n');
    fs.writeFileSync(path.join(output, 'pet.png'), sheet);
    const dist = path.join(root, 'dist');
    fs.mkdirSync(dist, {recursive:true});
    const archive = execFileSync('/usr/bin/zip', ['-q', '-X', '-', 'pet.json', 'pet.png'], {
        cwd: output, maxBuffer: 9 * 1024 * 1024
    });
    fs.writeFileSync(path.join(dist, 'LittleQing.zip'), archive);
    console.log(manifest.name, frames.length, 'frames,', sheet.length, 'bytes');
}
// Render the same authored vector pose at two sizes. No animation atlas is needed for a header.
async function exportBrand() {
    const brand = path.join(root, 'Resources/Brand');
    fs.mkdirSync(brand, { recursive: true });
    const pose = svgForFrame(0);
    for (const [file, size] of [['Qing', 156], ['WelcomeQing', 440], ['QingIcon', 848]]) {
        await sharp(pose).resize(size).ensureAlpha().png({compressionLevel:9}).toFile(path.join(brand, file + '.png'));
    }
}
(process.argv.includes('--brand') ? exportBrand() : exportPet()).catch(error => { console.error(error); process.exitCode = 1; });
