"""Produce only synthetic Via samples in a new folder, without a ROS installation."""
import math
from pathlib import Path
import struct
import sys

output = Path(sys.argv[1])
output.mkdir(mode=0o700, parents=True, exist_ok=False)
points = []
for index in range(520):
    azimuth = index * math.tau / 520
    x, y = math.cos(azimuth), math.sin(azimuth)
    for channel in range(-18, 14):
        slope = math.tan(channel * math.pi / 80)
        distance = min(4 / max(1e-5, abs(x)), 3 / max(1e-5, abs(y)))
        if slope < 0:
            distance = min(distance, -1.25 / slope)
        elif slope > 0:
            distance = min(distance, 1.75 / slope)
        if x > 0 and -1.8 < distance*y < -0.35 and distance*slope < 0.95:
            continue
        points.append((x*distance, y*distance, 1.25+slope*distance))
with (output / "室内扫描.pcd").open("wb") as file:
    file.write(("VERSION .7\nFIELDS x y z\nSIZE 4 4 4\nTYPE F F F\n"
                f"WIDTH {len(points)}\nHEIGHT 1\nPOINTS {len(points)}\nDATA binary\n").encode())
    for point in points:
        file.write(struct.pack("<fff", *point))

# A wheeled robot base, lidar housing, sensor mast and camera.
vertices = []
faces = []
def box(center, dimensions):
    first = len(vertices)
    for i in range(8):
        vertices.append(tuple(c + (0.5 if i & (1 << bit) else -0.5) * w
                              for bit, (c, w) in enumerate(zip(center, dimensions))))
    for face in [(0, 2, 3, 1), (4, 5, 7, 6), (0, 1, 5, 4), (2, 6, 7, 3), (0, 4, 6, 2), (1, 3, 7, 5)]:
        faces.append([first+i for i in face])

def wheel(x, y):
    first = len(vertices)
    n = 20
    for j in range(n):
        theta = j * math.tau / n
        for side in [-0.06,0.06]:
            vertices.append((x + 0.12*math.cos(theta), y+side, 0.12+0.12*math.sin(theta)))
        end = first + 2*((j+1) % n)
        faces.append([first+2*j, first+2*j+1, end+1, end])
    faces.append([first+2*j for j in range(n)])
    faces.append([first+2*j+1 for j in reversed(range(n))])

for x in [-0.24,0.24]:
    for y in [-0.30,0.30]:
        wheel(x, y)
for center, dimensions in [
    ((0,0,0.22), (0.86,0.48,0.17)), ((0.21,0,0.34), (0.18,0.18,0.09)),
    ((-0.22,0,0.52), (0.075,0.06,0.5)), ((-0.22,0,0.78), (0.16,0.28,0.09)),
    ((-0.125,-0.065,0.78), (0.05,0.05,0.05)), ((-0.125,0.065,0.78), (0.05,0.05,0.05))
]:
    box(center,dimensions)

with (output / "巡检小车.ply").open("w") as file:
    file.write(f"ply\nformat ascii 1.0\nelement vertex {len(vertices)}\n"
               "property float x\nproperty float y\nproperty float z\n"
               f"element face {len(faces)}\nproperty list uchar int vertex_indices\nend_header\n")
    for point in vertices:
        print(*point,file=file)
    for face in faces:
        print(len(face),*face,file=file)

(output / "巡检说明.md").write_text("""# ROS 2 · 室内巡检

[跳到点云](#激光雷达) · [跳到车体](#巡检小车)

## 激光雷达

打开 [室内扫描](室内扫描.pcd) 查看合成室内点云。鼠标拖动旋转，滚轮缩放，双击恢复原视角。

## 巡检小车

打开 [巡检小车](巡检小车.ply) 查看带车轮、传感器支架和双目相机的合成网格。

### 数据说明

两个模型均由本机脚本生成，无真实传感器数据。
""",encoding="utf-8")
